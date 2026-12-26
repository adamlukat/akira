-- Migration 20261224103014: delivery_and_loyalty
-- As applied to the akira-orders database.

alter table app.orders
  add column kind text not null default 'collect' check (kind in ('collect','delivery')),
  add column address text not null default '',
  add column fee int not null default 0,
  add column loyalty boolean not null default false,
  add column awarded boolean not null default false,
  add column points int not null default 0;

create table app.customers(
  phone text primary key,
  name text not null default '',
  orders int not null default 0,
  spent int not null default 0,
  points int not null default 0,
  joined_at timestamptz not null default now(),
  last_at timestamptz not null default now()
);
alter table app.customers enable row level security;
create index orders_phone_idx on app.orders(phone);

insert into app.settings(key, value) values ('delivery', '{"on": true, "fee": 0}'::jsonb) on conflict (key) do nothing;

create function app.norm_phone(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select case when d ~ '^234[0-9]{10}$' then '0' || substr(d, 4) else d end
  from (select regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g') d) s
$$;

create or replace function app.order_json(o app.orders, p_staff boolean) returns jsonb language sql stable set search_path = pg_catalog as $$
  select jsonb_build_object('no', o.no, 'name', o.name, 'note', o.note, 'items', o.items, 'total', o.total, 'status', o.status,
    'pay', o.pay, 'source', o.source, 'at', (extract(epoch from o.created_at) * 1000)::bigint, 'day', o.day)
    || jsonb_build_object('kind', o.kind, 'address', o.address, 'fee', o.fee, 'loyalty', o.loyalty, 'awarded', o.awarded, 'points', o.points)
    || case when p_staff then jsonb_build_object('id', o.id, 'phone', o.phone) else '{}'::jsonb end
$$;

-- Points: 1 per 100 naira of food and drink, added when the order is paid, taken back if it is cancelled.
create function app.award(p_id uuid) returns void language plpgsql set search_path = app, pg_catalog as $$
declare o app.orders; pts int;
begin
  select * into o from app.orders where id = p_id for update;
  if o.id is null or not o.loyalty or o.phone = '' or o.awarded then return; end if;
  pts := greatest((o.total - o.fee) / 100, 0);
  insert into app.customers(phone, name, orders, spent, points) values (o.phone, o.name, 1, o.total - o.fee, pts)
  on conflict (phone) do update set
    name = case when excluded.name <> '' then excluded.name else app.customers.name end,
    orders = app.customers.orders + 1, spent = app.customers.spent + excluded.spent,
    points = app.customers.points + excluded.points, last_at = now();
  update app.orders set awarded = true, points = pts where id = p_id;
end $$;

create function app.unaward(p_id uuid) returns void language plpgsql set search_path = app, pg_catalog as $$
declare o app.orders;
begin
  select * into o from app.orders where id = p_id for update;
  if o.id is null or not o.awarded then return; end if;
  update app.customers set points = greatest(points - o.points, 0), orders = greatest(orders - 1, 0), spent = greatest(spent - (o.total - o.fee), 0) where phone = o.phone;
  update app.orders set awarded = false, points = 0 where id = p_id;
end $$;

create or replace function public.get_menu() returns jsonb language sql stable security definer set search_path = app, pg_catalog as $$
  select jsonb_build_object(
    'menu', (select value from app.settings where key = 'menu'),
    'open', coalesce((select (value)::boolean from app.settings where key = 'phone_open'), true),
    'delivery', coalesce((select value from app.settings where key = 'delivery'), '{"on": false, "fee": 0}'::jsonb))
$$;

create function public.place_order(p_name text, p_phone text, p_note text, p_items jsonb, p_kind text, p_address text, p_loyalty boolean) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare v_name text := btrim(coalesce(p_name,'')); v_phone text := app.norm_phone(p_phone); v_note text := btrim(coalesce(p_note,''));
  v_kind text := coalesce(p_kind, 'collect'); v_addr text := btrim(coalesce(p_address,'')); v_fee int := 0; v_loyal boolean;
  d jsonb; pr record; o app.orders; n int;
begin
  if not coalesce((select (value)::boolean from app.settings where key = 'phone_open'), true) then raise exception 'closed'; end if;
  if length(v_name) not between 1 and 40 then raise exception 'bad_name'; end if;
  if v_phone !~ '^[0-9]{7,15}$' then raise exception 'bad_phone'; end if;
  if length(v_note) > 160 then raise exception 'bad_note'; end if;
  if v_kind not in ('collect','delivery') then raise exception 'bad_kind'; end if;
  if v_kind = 'delivery' then
    select value into d from app.settings where key = 'delivery';
    if not coalesce((d->>'on')::boolean, false) then raise exception 'no_delivery'; end if;
    if length(v_addr) not between 8 and 200 then raise exception 'bad_address'; end if;
    v_fee := greatest(coalesce((d->>'fee')::int, 0), 0);
  else v_addr := '';
  end if;
  select count(*) into n from app.orders where source = 'phone' and status = 'awaiting' and created_at > now() - interval '30 minutes';
  if n >= 80 then raise exception 'busy'; end if;
  select count(*) into n from app.orders where source = 'phone' and status = 'awaiting' and phone = v_phone;
  if n >= 2 then raise exception 'too_many'; end if;
  v_loyal := coalesce(p_loyalty, false) or exists (select 1 from app.customers where phone = v_phone);
  select * into pr from app.price_items(p_items);
  insert into app.orders(day, no, name, phone, note, items, total, status, source, kind, address, fee, loyalty)
    values (app.today(), app.next_no(), v_name, v_phone, v_note, pr.o_items, pr.o_total + v_fee, 'awaiting', 'phone', v_kind, v_addr, v_fee, v_loyal) returning * into o;
  return jsonb_build_object('token', o.token, 'order', app.order_json(o, false));
end $$;

create or replace function public.place_order(p_name text, p_phone text, p_note text, p_items jsonb) returns jsonb language sql security definer set search_path = app, pg_catalog as $$
  select public.place_order(p_name, p_phone, p_note, p_items, 'collect', '', false)
$$;

create or replace function public.get_order(p_token uuid) returns jsonb language sql stable security definer set search_path = app, pg_catalog as $$
  select app.order_json(o, false) || jsonb_build_object('balance', case when o.loyalty then coalesce((select c.points from app.customers c where c.phone = o.phone), 0) end)
  from app.orders o where o.token = p_token
$$;

create function public.staff_place(p_pass text, p_name text, p_note text, p_pay text, p_items jsonb, p_phone text, p_loyalty boolean) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('staff', p_pass); pr record; o app.orders; v_phone text := app.norm_phone(p_phone); v_loyal boolean;
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  if p_pay is null or p_pay not in ('Cash','Transfer','Card') then raise exception 'bad_pay'; end if;
  if length(coalesce(p_name,'')) > 40 or length(coalesce(p_note,'')) > 160 then raise exception 'bad_name'; end if;
  if v_phone <> '' and v_phone !~ '^[0-9]{7,15}$' then raise exception 'bad_phone'; end if;
  v_loyal := v_phone <> '' and (coalesce(p_loyalty, false) or exists (select 1 from app.customers where phone = v_phone));
  select * into pr from app.price_items(p_items);
  insert into app.orders(day, no, name, phone, note, items, total, status, pay, source, loyalty)
    values (app.today(), app.next_no(), btrim(coalesce(p_name,'')), v_phone, btrim(coalesce(p_note,'')), pr.o_items, pr.o_total, 'new', p_pay, 'till', v_loyal) returning * into o;
  perform app.award(o.id);
  select * into o from app.orders where id = o.id;
  return jsonb_build_object('ok', true, 'order', app.order_json(o, true));
end $$;

create or replace function public.staff_place(p_pass text, p_name text, p_note text, p_pay text, p_items jsonb) returns jsonb language sql security definer set search_path = app, pg_catalog as $$
  select public.staff_place(p_pass, p_name, p_note, p_pay, p_items, '', false)
$$;

create or replace function public.staff_update(p_pass text, p_id uuid, p_status text, p_pay text default null) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('staff', p_pass); o app.orders; was text;
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  select * into o from app.orders where id = p_id for update;
  if o.id is null then raise exception 'not_found'; end if;
  if p_status not in ('new','preparing','ready','collected','cancelled') then raise exception 'bad_status'; end if;
  if o.status in ('collected','cancelled') then raise exception 'closed_order'; end if;
  was := o.status;
  if was = 'awaiting' and p_status <> 'cancelled' then
    if p_pay is null or p_pay not in ('Cash','Transfer','Card') then raise exception 'bad_pay'; end if;
    update app.orders set pay = p_pay where id = p_id;
  end if;
  update app.orders set status = p_status, updated_at = now() where id = p_id;
  if p_status = 'cancelled' then perform app.unaward(p_id);
  elsif was = 'awaiting' then perform app.award(p_id);
  end if;
  select * into o from app.orders where id = p_id;
  return jsonb_build_object('ok', true, 'order', app.order_json(o, true));
end $$;

create function public.manager_customers(p_pass text) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('manager', p_pass);
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  return jsonb_build_object('ok', true, 'customers', coalesce((select jsonb_agg(j) from (
    select jsonb_build_object('phone', c.phone, 'name', c.name, 'orders', c.orders, 'spent', c.spent, 'points', c.points,
      'joined', (c.joined_at at time zone 'Africa/Lagos')::date, 'last', (c.last_at at time zone 'Africa/Lagos')::date) j
    from app.customers c order by c.points desc, c.last_at desc limit 5000) s), '[]'::jsonb));
end $$;

create function public.manager_set_delivery(p_pass text, p_on boolean, p_fee int) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('manager', p_pass); v jsonb;
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  if p_fee is null or p_fee < 0 or p_fee > 100000 then raise exception 'bad_fee'; end if;
  v := jsonb_build_object('on', coalesce(p_on, false), 'fee', p_fee);
  insert into app.settings(key, value) values ('delivery', v) on conflict (key) do update set value = excluded.value;
  return jsonb_build_object('ok', true, 'delivery', v);
end $$;

revoke execute on all functions in schema app from public, anon, authenticated;
revoke execute on function public.place_order(text,text,text,jsonb,text,text,boolean), public.staff_place(text,text,text,text,jsonb,text,boolean),
  public.manager_customers(text), public.manager_set_delivery(text,boolean,int) from public;
grant execute on function public.place_order(text,text,text,jsonb,text,text,boolean), public.staff_place(text,text,text,text,jsonb,text,boolean),
  public.manager_customers(text), public.manager_set_delivery(text,boolean,int) to anon, authenticated;

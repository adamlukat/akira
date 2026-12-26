-- Migration 20261224102309: akira_orders_schema
-- As applied to the akira-orders database.

create extension if not exists pgcrypto with schema extensions;
create schema if not exists app;
revoke all on schema app from public, anon, authenticated;

create table app.settings(key text primary key, value jsonb not null);
create table app.counters(day date primary key, n int not null);
create table app.fails(id bigint generated always as identity primary key, kind text not null, at timestamptz not null default now());
create table app.orders(
  id uuid primary key default gen_random_uuid(),
  token uuid not null unique default gen_random_uuid(),
  day date not null,
  no int not null,
  name text not null default '',
  phone text not null default '',
  note text not null default '',
  items jsonb not null,
  total int not null,
  status text not null check (status in ('awaiting','new','preparing','ready','collected','cancelled')),
  pay text not null default '' check (pay in ('','Cash','Transfer','Card')),
  source text not null check (source in ('phone','till')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(day,no)
);
create index orders_status_idx on app.orders(status);
create index orders_created_idx on app.orders(created_at);
alter table app.settings enable row level security;
alter table app.counters enable row level security;
alter table app.fails enable row level security;
alter table app.orders enable row level security;

create function app.today() returns date language sql stable set search_path = pg_catalog as $$ select (now() at time zone 'Africa/Lagos')::date $$;

create function app.next_no() returns int language plpgsql set search_path = app, pg_catalog as $$
declare v int;
begin
  insert into app.counters(day,n) values (app.today(),1)
  on conflict (day) do update set n = app.counters.n + 1 returning n into v;
  return v;
end $$;

create function app.price_items(p_items jsonb, out o_items jsonb, out o_total int) language plpgsql stable set search_path = app, pg_catalog as $$
declare menu jsonb; it jsonb; m jsonb; g jsonb; op jsonb; base int; unit int; q int; labels text[]; gi int; oname text; oprice int; seen text[]; k text; multi boolean;
begin
  select value into menu from app.settings where key = 'menu';
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 30 then raise exception 'bad_items'; end if;
  o_items := '[]'::jsonb; o_total := 0;
  for it in select * from jsonb_array_elements(p_items) loop
    if jsonb_typeof(it) <> 'object' or coalesce(it->>'q','') !~ '^[0-9]{1,2}$' then raise exception 'bad_items'; end if;
    q := (it->>'q')::int;
    if q < 1 or q > 20 then raise exception 'bad_items'; end if;
    select e into m from jsonb_array_elements(menu) e where e->>'cat' = it->>'cat' limit 1;
    if m is null then raise exception 'bad_items'; end if;
    select (e->>1)::int into base from jsonb_array_elements(m->'items') e where e->>0 = it->>'n' limit 1;
    if base is null then raise exception 'bad_items'; end if;
    unit := base; labels := '{}'; seen := '{}';
    if it ? 'o' and jsonb_typeof(it->'o') = 'array' then
      if jsonb_array_length(it->'o') > 20 then raise exception 'bad_items'; end if;
      for op in select * from jsonb_array_elements(it->'o') loop
        if jsonb_typeof(op) <> 'array' or coalesce(op->>0,'') !~ '^[0-9]$' then raise exception 'bad_items'; end if;
        gi := (op->>0)::int; oname := op->>1;
        g := m->'opts'->gi;
        if g is null or jsonb_typeof(g) <> 'object' then raise exception 'bad_items'; end if;
        oprice := null;
        select (e->>1)::int into oprice from jsonb_array_elements(g->'list') e where e->>0 = oname limit 1;
        if oprice is null then raise exception 'bad_items'; end if;
        multi := coalesce((g->>'multi')::boolean, false);
        k := case when multi then gi::text || ':' || oname else gi::text end;
        if k = any(seen) then raise exception 'bad_items'; end if;
        seen := seen || k;
        if not multi and oname = g->>'def' then continue; end if;
        unit := unit + oprice;
        labels := labels || (case when multi then oname else oname || ' ' || coalesce(g->>'label','') end);
      end loop;
    end if;
    o_items := o_items || jsonb_build_array(jsonb_build_object('n', it->>'n', 'q', q, 'p', unit, 'cat', m->>'cat', 'opts', to_jsonb(labels)));
    o_total := o_total + unit * q;
  end loop;
end $$;

create function app.order_json(o app.orders, p_staff boolean) returns jsonb language sql stable set search_path = pg_catalog as $$
  select jsonb_build_object('no', o.no, 'name', o.name, 'note', o.note, 'items', o.items, 'total', o.total, 'status', o.status,
    'pay', o.pay, 'source', o.source, 'at', (extract(epoch from o.created_at) * 1000)::bigint, 'day', o.day)
    || case when p_staff then jsonb_build_object('id', o.id, 'phone', o.phone) else '{}'::jsonb end
$$;

create function app.check_pass(p_kind text, p_pass text) returns text language plpgsql set search_path = app, extensions, pg_catalog as $$
declare h text; n int;
begin
  select count(*) into n from app.fails where kind = p_kind and at > now() - interval '10 minutes';
  if n >= 15 then return 'locked'; end if;
  select value->>'hash' into h from app.settings where key = 'pass_' || p_kind;
  if h is not null and p_pass is not null and length(p_pass) between 4 and 64 and extensions.crypt(p_pass, h) = h then return 'ok'; end if;
  insert into app.fails(kind) values (p_kind);
  return 'wrong';
end $$;

create function public.get_menu() returns jsonb language sql stable security definer set search_path = app, pg_catalog as $$
  select jsonb_build_object(
    'menu', (select value from app.settings where key = 'menu'),
    'open', coalesce((select (value)::boolean from app.settings where key = 'phone_open'), true))
$$;

create function public.place_order(p_name text, p_phone text, p_note text, p_items jsonb) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare v_name text := btrim(coalesce(p_name,'')); v_phone text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g'); v_note text := btrim(coalesce(p_note,''));
  pr record; o app.orders; n int;
begin
  if not coalesce((select (value)::boolean from app.settings where key = 'phone_open'), true) then raise exception 'closed'; end if;
  if length(v_name) not between 1 and 40 then raise exception 'bad_name'; end if;
  if v_phone !~ '^\+?[0-9]{7,15}$' then raise exception 'bad_phone'; end if;
  if length(v_note) > 160 then raise exception 'bad_note'; end if;
  select count(*) into n from app.orders where source = 'phone' and status = 'awaiting' and created_at > now() - interval '30 minutes';
  if n >= 80 then raise exception 'busy'; end if;
  select count(*) into n from app.orders where source = 'phone' and status = 'awaiting' and phone = v_phone;
  if n >= 2 then raise exception 'too_many'; end if;
  select * into pr from app.price_items(p_items);
  insert into app.orders(day, no, name, phone, note, items, total, status, source)
    values (app.today(), app.next_no(), v_name, v_phone, v_note, pr.o_items, pr.o_total, 'awaiting', 'phone') returning * into o;
  return jsonb_build_object('token', o.token, 'order', app.order_json(o, false));
end $$;

create function public.get_order(p_token uuid) returns jsonb language sql stable security definer set search_path = app, pg_catalog as $$
  select app.order_json(o, false) from app.orders o where o.token = p_token
$$;

create function public.cancel_order(p_token uuid) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare o app.orders;
begin
  update app.orders set status = 'cancelled', updated_at = now() where token = p_token and status = 'awaiting' returning * into o;
  if o.id is null then select * into o from app.orders where token = p_token; end if;
  if o.id is null then return null; end if;
  return app.order_json(o, false);
end $$;

create function public.staff_orders(p_pass text) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('staff', p_pass);
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  return jsonb_build_object('ok', true,
    'open', coalesce((select (value)::boolean from app.settings where key = 'phone_open'), true),
    'orders', coalesce((select jsonb_agg(app.order_json(o, true) order by o.created_at desc) from app.orders o
       where o.day = app.today() or o.status in ('awaiting','new','preparing','ready')), '[]'::jsonb));
end $$;

create function public.staff_place(p_pass text, p_name text, p_note text, p_pay text, p_items jsonb) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('staff', p_pass); pr record; o app.orders;
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  if p_pay is null or p_pay not in ('Cash','Transfer','Card') then raise exception 'bad_pay'; end if;
  if length(coalesce(p_name,'')) > 40 or length(coalesce(p_note,'')) > 160 then raise exception 'bad_name'; end if;
  select * into pr from app.price_items(p_items);
  insert into app.orders(day, no, name, note, items, total, status, pay, source)
    values (app.today(), app.next_no(), btrim(coalesce(p_name,'')), btrim(coalesce(p_note,'')), pr.o_items, pr.o_total, 'new', p_pay, 'till') returning * into o;
  return jsonb_build_object('ok', true, 'order', app.order_json(o, true));
end $$;

create function public.staff_update(p_pass text, p_id uuid, p_status text, p_pay text default null) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('staff', p_pass); o app.orders;
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  select * into o from app.orders where id = p_id for update;
  if o.id is null then raise exception 'not_found'; end if;
  if p_status not in ('new','preparing','ready','collected','cancelled') then raise exception 'bad_status'; end if;
  if o.status in ('collected','cancelled') then raise exception 'closed_order'; end if;
  if o.status = 'awaiting' and p_status <> 'cancelled' then
    if p_pay is null or p_pay not in ('Cash','Transfer','Card') then raise exception 'bad_pay'; end if;
    update app.orders set pay = p_pay where id = p_id;
  end if;
  update app.orders set status = p_status, updated_at = now() where id = p_id returning * into o;
  return jsonb_build_object('ok', true, 'order', app.order_json(o, true));
end $$;

create function public.staff_set_open(p_pass text, p_open boolean) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('staff', p_pass);
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  insert into app.settings(key, value) values ('phone_open', to_jsonb(coalesce(p_open, true)))
    on conflict (key) do update set value = excluded.value;
  return jsonb_build_object('ok', true, 'open', coalesce(p_open, true));
end $$;

create function public.manager_orders(p_pass text, p_all boolean default false) returns jsonb language plpgsql security definer set search_path = app, pg_catalog as $$
declare r text := app.check_pass('manager', p_pass);
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  return jsonb_build_object('ok', true, 'orders', coalesce((select jsonb_agg(j) from (
    select app.order_json(o, true) j from app.orders o where coalesce(p_all, false) or o.day = app.today()
    order by o.created_at desc limit 5000) s), '[]'::jsonb));
end $$;

create function public.manager_set_pass(p_pass text, p_kind text, p_new text) returns jsonb language plpgsql security definer set search_path = app, extensions, pg_catalog as $$
declare r text := app.check_pass('manager', p_pass);
begin
  if r <> 'ok' then return jsonb_build_object('ok', false, 'error', r); end if;
  if p_kind not in ('staff','manager') then raise exception 'bad_kind'; end if;
  if p_new is null or length(p_new) not between 4 and 64 then raise exception 'bad_new'; end if;
  insert into app.settings(key, value) values ('pass_' || p_kind, jsonb_build_object('hash', extensions.crypt(p_new, extensions.gen_salt('bf', 8))))
    on conflict (key) do update set value = excluded.value;
  delete from app.fails where kind = p_kind;
  return jsonb_build_object('ok', true);
end $$;

revoke execute on all functions in schema app from public, anon, authenticated;
revoke execute on all functions in schema public from public;
grant execute on function public.get_menu(), public.place_order(text,text,text,jsonb), public.get_order(uuid), public.cancel_order(uuid),
  public.staff_orders(text), public.staff_place(text,text,text,text,jsonb), public.staff_update(text,uuid,text,text), public.staff_set_open(text,boolean),
  public.manager_orders(text,boolean), public.manager_set_pass(text,text,text) to anon, authenticated;

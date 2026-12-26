AKIRA SALES SYSTEM
==================

This folder holds everything that makes up the Akira ordering and sales system.

live-site/            The hosted system, live at https://akira-order.vercel.app
  index.html          Customer page: scan the QR code, order from a phone, collect or delivery, Akira Rewards.
  staff.html          Staff page (https://akira-order.vercel.app/staff): till, kitchen, passcode-locked sales,
                      rewards members, delivery settings, passcode changes.
  vercel.json         Hosting settings (clean /staff address, no search indexing of the staff page).

database/             The database behind the live site (Supabase project "akira-orders").
  01_akira_orders_schema.sql        Tables and the passcode-checked functions the pages call.
  02_delivery_and_loyalty.sql       Delivery, saved contacts and rewards points.
  03_seed_menu_and_passcodes.sql    The menu and settings. Set your own passcodes in it before running.
                      Run the three files in order on a new Supabase project to rebuild the database.

claude-till/          The first version: a staff till that runs inside Claude as an artifact.
  index.html          Works only in Claude (it uses Claude's shared database). It does not see phone orders.

Akira QR Order Card.pdf   A5 counter card whose code opens the customer page.

HOW THE LIVE SITE CONNECTS
--------------------------
Both pages talk to the database over the internet using the address and public key written near the
top of each page's script (the lines starting  const API=  and  const KEY=). The key is a public one:
it can only call the functions in the database files, and staff and sales functions also need a passcode.
To point the pages at a different database, change those two lines.

To host the pages elsewhere, upload the three files in live-site/ to any static web host.

PASSCODES
---------
The staff and manager passcodes are not in this folder. They are stored in the database in scrambled
form and can be changed from the Sales screen, under "Change a passcode".

CHANGING THE MENU
-----------------
The live site reads its menu from the database (the 'menu' row in app.settings), so prices are checked
on the server and both pages stay in step. Edit that row, not the pages.

STATUS
------
The pages were tested end to end against a stand-in backend, and the live customer page was confirmed
to load the real menu. Placing, paying and cancelling orders against the real database has not been
tested yet. Do a full trial order (phone order, mark paid, kitchen steps, sales) before using it in service.

# Salon Desktop App: Design

Status: design approved by the owner on 2026-12-03, after testing the mockup (`mockup/index.html`). Section 10 was added while planning and is reviewed together with the plan.

How to read this: lines marked **(proposal)** were filled in by Claude and can be changed. Everything else was decided by the owner.

Screens: https://claude.ai/artifact/WyydvR2taXpRWusg6du3gL (direction A). Prices, names and percentages there are examples.

## 1. What we are building and why

A Windows app for barber salons, sold under the owner's own brand. A salon uses it at the front desk to run bookings, WhatsApp chats, cuts, staff and money, and to print receipts.

| Edition | What it has |
|---|---|
| Online | Everything, plus the WhatsApp bot |
| Offline | Everything except WhatsApp and the bot. All data stays on the salon's PC |

Each buyer sees their own salon name and logo, and picks a color theme.

### Success means
- The desk keeps taking bookings and payments when the internet is down.
- Every cut is saved with its barber, and payouts are always correct.
- Adding a new buyer needs no change to the bot's code.
- One salon can never see another salon's data.
- The current salon's bot keeps working as it does today.

### Not included in version 1
- Phone app for owners.
- Separate logins for each worker.
- More than one main PC per salon. **(proposal)**
- English screens. All text is kept in one place so English can be added later. **(proposal)**
- Tax invoices or government e-receipts. **(proposal)**
- Card machine connection. The app only records that a card was used. **(proposal)**

### Must never happen
- Changing the replies or steps of the live bot that already work.
- A lost payment or cut.
- A locked number, such as a payout, showing without the admin password.

## 2. Decisions already made

- Flutter for Windows. The PC already has Flutter 3.44.4 with the Windows build tools, and `flutter doctor` shows no problems.
- One n8n and one shared Supabase. Every row has a `tenant_id` (the salon it belongs to).
- Each buyer brings their own Meta WhatsApp Business account. The owner hosts n8n and does every setup.
- One login per salon. Critical actions need an admin password, and this works without internet.
- Online edition without internet: bookings, payments, printing and password actions all work. The bot answers customers with "unavailable now".
- The app always allows new bookings.
- Look: Signboard. Themes: Signboard, Mint, Rose, Night.
- Button word: تم, never خلص.
- The pixtaha guide is inspiration only.

## 3. Screens and rules

### 3.1 Bookings (الحجوزات), no password
- Shows the current time window large, one block per barber, and later windows in a strip.
- Add, move or cancel a booking. Walk-in customers are added here too.
- Time windows, places per window, day off and working hours come from settings. The current salon has six 2-hour windows from 1 PM to 1 AM, 3 places each, up to 7 days ahead.
- تم opens payment. Payment screen: add services or products, choose cash, card, InstaPay or wallet, enter the amount paid, see the change. A discount needs the password.
- Confirming payment saves the sale, one cut for each service, and the receipt number.

### 3.2 Cuts (القصات), password
- Filters: date, barber, service, payment, price, status. They can be combined.
- Search by customer or receipt number. Every column can be sorted both ways.
- Totals follow the filters: cuts, income, barbers' share, salon's share.
- Edit any field. The app first shows what will change. A reason is required, and old values stay in the cut's history.
- A cut can be cancelled but never erased.
- If the barber was already paid for that cut, the difference goes into his next pay. If that day's cash was closed, the difference goes into today's cash. **(proposal)**

### 3.3 WhatsApp chats, no password, Online only
- Chat list with unread counts, the conversation, and the customer's next booking.
- Saves customer, bot and staff messages, including pictures and voice notes.
- "أنا هرد" pauses the bot for that chat. "رجّع البوت" starts it again. It also restarts after 12 hours without a staff reply. **(proposal)**
- Shows when Meta's 24-hour reply window ends. After that only approved templates can be sent.
- Works with customers who hide their phone number.

### 3.4 Staff (الفريق)
- Two categories: barbers and workers.
- No password: see schedules, mark someone off today.
- Password: cut counts, payouts, records, pay settings, add, edit or remove staff.
- A barber's record lists every cut with customer, service, price, share and receipt. It also shows advances and what he is still owed, and can be printed.
- Pay type per barber: a percentage of each cut, or a fixed monthly salary. (Changed by the owner on 2026-12-03. It replaces the earlier three types, which the canvas and mockup still show.)
- The pay rule is copied into each cut when it is saved. Changing the rule affects new cuts only. Editing an old cut uses the rule copied into it. If the edit changes the barber, it uses the new barber's rule from that day.
- Workers have a fixed salary and advances. **(proposal)**

### 3.5 Money (الحسابات), password
- Today: income by payment type, expenses, each barber's share, cash that should be in the drawer, close the day.
- Expenses: date, type, amount, note.
- Salaries: base, share, advances, net pay. "اصرف واطبع" pays and prints.
- Stock: amount, minimum, buying price, selling price. Selling a product lowers its stock. Products are not cuts and add nothing to a barber's payout.
- Close the day: staff type the counted cash, and the app saves any difference. **(proposal)**
- Screens still to draw in the same look: expenses, close the day, settings, setup. **(proposal)**

### 3.6 Receipts
- 80 mm paper, with the salon's logo and name, number, date, customer, barber, items, total, discount, paid and change.
- Numbers never repeat inside a salon. An edited sale prints a new receipt that names the old one. **(proposal)**
- The receipt is drawn as a picture and sent to the printer, so Arabic letters do not depend on the printer. **(proposal)**
- If printing fails, the sale stays saved and the app offers to print again.

### 3.7 Admin password
Needed for: the cuts list, cut counts, payouts, records, editing or cancelling a cut, discounts, refunds, expenses, الحسابات, prices, pay settings, staff changes, advances, salaries, closing the day, and salon settings.

Rules **(proposal)**:
- Asked for each action. A password screen stays open until you leave it, or for 5 minutes without use.
- 5 wrong tries lock it for 10 minutes. Every use is saved with time and action.
- It is checked on the PC, so it needs no internet. Only a salted slow hash is stored (Argon2id).
- Forgotten password: the owner resets it with a one-time code made for that PC.
- Limit: a computer expert with access to the PC might get around it. The local database is encrypted with a key held by Windows to make this harder.

## 4. How it works inside

### 4.1 App
Both editions are the same app. Every screen reads and writes a local encrypted SQLite database. Only the Online edition has the sync, chat and WhatsApp parts. Money is saved as whole piastres, never decimals. Times are saved in UTC and shown in the salon's time zone.

Parts, each testable alone:
1. Rules: payouts, totals, places, receipt numbers. No screen or database code.
2. Local database.
3. Screens and themes.
4. Printing.
5. Password lock.
6. Sync (Online).
7. Chats (Online).

### 4.2 Data
Every table has `tenant_id`, a UUID made on the PC, created and updated times. Main tables:

| Table | Holds |
|---|---|
| tenants, settings | Salon name, logo, theme, hours, windows, places |
| staff, staff_days, pay_rules | Barbers, workers, days off, pay type (percentage or salary) with start date |
| services, products, stock_moves | Prices, service switches (app, bot) and stock |
| customers | Name, phone (can be empty), WhatsApp id |
| bookings | Customer, barber, date, window, services, status, source (bot, desk), reminded time |
| sales, sale_items, payments | One sale per visit. Items are services or products. Payments and refunds |
| cuts, cut_history | One per service: barber, price, share, copied pay rule, status. Every old value |
| expenses, advances, salary_payments, day_closes | Money out and day totals |
| receipts | Number, sale, printed times |
| audit_log | Password actions |
| chats, messages, bot_sessions | WhatsApp, Online only |

Cut status: saved, cancelled. A cut points to its barber by id, not by name.

### 4.3 Keeping old and new apart
The live bot and Vercel dashboard read the whole `reservations` table and skip database security. A second salon's rows there would break the place counts. So the new app uses new tables in a separate schema of the same Supabase. The live tables stay untouched. The current salon's data is copied over only when that salon moves. Vercel stays until then.

### 4.4 Security
- The app signs in with the salon's login. Its token holds the `tenant_id`, and row security on every table allows only that salon.
- The app never holds the service key.
- The bot's database role also sets the salon for each query, so row security applies to n8n too. Automatic tests try to read another salon's data and must fail.
- WhatsApp tokens and app secrets sit in Supabase Vault. Only n8n can read them.
- Pictures and voice notes sit in a private bucket, in a folder per salon.

### 4.5 Sync (Online)
- Every change is saved on the PC first, then queued and sent in order. Sending the same change twice has no effect.
- Money, cuts and staff have one writer (the main PC), so they cannot conflict.
- Bookings have two writers (desk and bot). The server keeps both and never deletes one silently.

### 4.6 Internet loss
1. While open, the app checks in every 30 seconds.
2. If the salon is in working hours and 2 minutes pass with no check-in, the bot answers "unavailable now". It sends this at most once every 10 minutes per customer. **(proposal)**
3. The app always allows bookings, even during those 2 minutes.
4. When the internet returns, the app sends its bookings first, then checks in, and the bot starts again.
5. If the bot and the desk both filled the last place, the window shows for example "4 من 3" with an alert. Staff choose which booking to move. Nothing is cancelled automatically.
6. Closing the app normally tells the server, and the bot keeps working. Outside working hours the bot always works.
7. A power cut in working hours looks like lost internet, so the bot is unavailable until the PC is back.

Known result of rule 3: an extra booking can happen in the 2 minutes before the bot stops, or while the app books without internet outside working hours.

Suggested text: "الحجز على واتساب مش متاح دلوقتي. جرّب بعد شوية أو كلمنا على [رقم الصالون]." **(proposal)**

### 4.7 Bot for many salons
The live workflow `ValuwlCKXRdDokCC` is not edited. A copy becomes the shared bot. Reply texts and steps stay the same. Only where data comes from changes:
- Salon name, phone, barbers, services shown in the bot, windows, places and Telegram ids come from the salon's settings.
- Sessions move from n8n static data to `bot_sessions`.
- Place counting reads only that salon, barber and day, and the booking is saved in one safe step that checks places.
- Booking numbers: today's are the last 6 digits of the clock, and a repeat is silently dropped. The copy makes a new number and tries again.
- Messages are saved, the bot pause is checked, and the internet check runs first.
- Reminders run for every salon and use an approved Meta template, because free text fails after 24 hours. `reminded_at` stops repeats.
- The Telegram token moves into an n8n credential. The owner must replace the current token in BotFather.

How each buyer's Meta account reaches one n8n:

| Way | Result |
|---|---|
| A. One WhatsApp Trigger workflow per buyer | Simple, but one more workflow to copy and fix for every buyer |
| **B. One shared Webhook (chosen, proposal)** | Every buyer's Meta app uses the same address. The bot finds the salon by `phone_number_id`, checks Meta's signature with that salon's secret, and sends with that salon's token. A new buyer is only new settings |
| C. All numbers under the owner's Meta account | Against the decision that buyers bring their own account |

The copy is tested beside the live bot with a test number: the same messages must give the same replies. The current salon moves only after the owner agrees, and can move back.

### 4.8 Selling, setup and updates (proposal)
- The owner runs a setup screen: salon name, logo, theme, hours, staff, services, prices, printer, admin password, edition.
- Each PC gets a license file signed by the owner. It works offline.
- Offline edition: automatic daily backup to a chosen folder or USB, plus restore.
- Online edition: Supabase holds a copy of all data except the password.
- Updates install from a signed package. The app makes a backup first.

## 5. Approaches considered

| Choice | Options | Picked | Why |
|---|---|---|---|
| App tool | Electron, Tauri, Flutter, .NET | Flutter (owner) | Already installed, can become a phone app later. Cost: screens are redrawn, and Arabic printing must be tested first |
| No internet | Everything stops; only payments work; everything but chats works | Everything but chats (owner) | The desk never stops. Cost: an extra booking is possible, handled in 4.6 |
| Database | One per buyer, or shared | Shared with tenant_id (owner) | Less to run. Cost: needs strict salon separation, see 4.4 |
| Old data | Add tenant_id to live tables, or new tables | New tables (proposal) | The live bot cannot be affected |

## 6. Order of work

This is three projects. Each gets its own plan and is usable when finished.

1. **Offline app.** Starts with a small printing test on a real 80 mm printer, because that is the biggest risk. Then bookings, payments, receipts, cuts, staff, money, password, themes, license and backup.
2. **Online sync.** Shared database, salon separation, sign-in, queue, internet-loss rules.
3. **Bot and chats.** Shared bot copy, chats tab, media, templates, moving the current salon.

## 7. Testing

- Rules: automatic tests for every pay type, edits to paid cuts, refunds, closed days and receipt numbers.
- Sync: cut the connection at each step. Nothing is lost or doubled.
- Salon separation: tests for every table, from the app and from n8n.
- Bot copy: recorded conversations compared with live replies.
- Screens: each compared with the canvas, at 1366×768 and 1440×900.

## 8. Left to the builder

Flutter packages, file layout, exact column types, retry timing, animation.

## 9. Open items for the owner

- Final product name ("Maqas" is a placeholder).
- Printer model for the first test.
- Replace the Telegram token.

## 10. Added after the mockup

Shown to the owner with the mockup, with no change asked:
- A barber's share comes from the full price. The salon pays for a discount.
- A locked screen asks for the password once. Actions inside it do not ask again until it closes.
- A full window shows a warning, then allows the booking.
- Salaries and advances come out of the cash drawer.
- A cancelled cut can be viewed but not edited.

Decided by the owner after the mockup:
- The app starts with default services, all off and with no price: قص الشعر، قص اللحية، خيط wax، بخار، تنظيف البشرة، ماسك، سشوار، ماسك للشعر. When the admin turns one on, the app asks for its price.
- The admin can add a service at any time, behind the password.
- Each service has two switches: show in the app's new booking window, and show in the bot. The bot switch only appears in the Online edition.
- Offline and Online are the same app. The license decides which parts open.

How service switches work **(proposal)**:
- The app switch also controls the service list on the payment screen.
- Hiding a service changes nothing in old bookings, cuts or receipts. A booking that already has it can still be paid.
- A service needs a name and a price before it can be shown.
- A barber on a fixed salary has a share of 0 for each cut. His cuts are still saved and counted.
- If every service is hidden from the bot, the bot says booking is unavailable.

Found while planning **(proposal)**:
- **Work day:** the salon closes at 1 AM, so a sale at 12:30 AM belongs to the day before. The work day changes at 6 AM, and the hour is a setting.
- **What a barber is owed:** one running balance. It is all shares and salaries, minus all advances and payments. A change to an old cut reaches his next pay without extra steps.
- **Payments are never rewritten.** A changed price or payment type adds new payment lines dated today, so a closed day never changes.
- **Closed day:** its expenses cannot be edited. A sale made after closing is allowed, and the day can be closed again.
- **Cash at the start of a day:** a fixed amount in settings. The sample is 500.
- **Backups:** the main database only opens on its own PC. Backups therefore use a recovery code made at setup. Without that code, a backup cannot be opened on a new PC.
- **Upgrade:** Offline becomes Online with a new license and the owner's bot setup. Project 2 sends the data already on the PC to Supabase.
- **Time zone:** the app uses the PC's time zone.
- **Online edition in project 1:** the WhatsApp tab stays hidden until project 3.

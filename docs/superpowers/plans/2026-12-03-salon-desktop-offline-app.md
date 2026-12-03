# Salon Desktop Offline App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the Windows app a salon can use with no internet: bookings, payments, receipts, cuts, staff, money, admin password, themes, license and backup.

**Architecture:** Plain Dart rules (no screens, no database) sit at the bottom. Repositories save to one encrypted local SQLite database. Screens only call repositories. Every change runs in one database transaction, so a crash leaves all of it or none of it.

**Tech Stack:** Flutter 3.44.4 / Dart 3.12.2, drift 2.35.4, sqlite3 3.9.2 (with `sqlite3mc` encryption), flutter_riverpod 3.5.0, cryptography 2.9.0, pdf 3.13.1, printing 5.15.1, win32 6.4.0, file_selector 1.1.0, uuid 4.6.0, msix 3.18.0.

**Spec:** [docs/superpowers/specs/2026-12-03-salon-desktop-app-design.md](../specs/2026-12-03-salon-desktop-app-design.md). Section 10 holds rules added after the mockup. The mockup `mockup/index.html` shows the exact look and Arabic words, except where the spec changed later (pay types and service switches). It is throwaway: copy its words and colors, not its code.

## Global Constraints

- App folder: `desktop/`. Package name: `salon_desk`. Nothing outside `desktop/` changes.
- Never edit n8n workflow `ValuwlCKXRdDokCC`, `vercel-dashboard/`, or the live Supabase tables.
- Arabic only, right to left. All text lives in `lib/strings.dart`.
- Button word is تم, never خلص.
- Money is `int` piastres (100 = 1 pound). Never `double`.
- Times are saved in UTC. Work days are saved as text `YYYY-MM-DD`.
- Every table has `id` (UUID text), `tenantId`, `createdAt`, `updatedAt`. No row is deleted.
- A barber's share uses the price before discount.
- Screens fit 1366×768 and 1440×900 with no overflow.
- Fonts: Lalezar (titles), Tajawal (text). Square corners, no shadows. Themes: Signboard, Mint, Rose, Night, with the values in `TH` and `TK` in the mockup script.
- Text contrast is at least 4.5:1. Buttons are at least 44 px high. Everything works by keyboard.
- Work on git branch `desktop-app`. The repo already has 30 staged deletions that are not ours, so commit with `git add desktop` then `git commit -m "..." -- desktop`. Never push.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- All commands run inside `desktop/`.

## Review Focus

1. **Work after midnight:** a sale, booking or closing at 12:30 AM belongs to the day before. Tests in Tasks 2, 7 and 10.
2. **Double click on تم, or a crash while saving:** exactly one sale, one receipt number, one cut per service. Test in Task 8.
3. **Arabic digits and commas typed as money** (`١٢٠`, `1,200`): accepted. Letters, negatives and empty: refused with a message. Test in Task 2.
4. **PC clock moved backward:** the app warns and does not reuse a receipt number. Test in Task 8.
5. **Broken, full or missing backup drive:** the app keeps working and shows when the last good backup was. Test in Task 17.

## Files

| Path in `desktop/` | Job |
|---|---|
| `lib/core/` | Rules: money, work day, windows, payouts, totals, wages |
| `lib/db/` | Tables, key, opening the database |
| `lib/data/` | One repository per area |
| `lib/security/` | Password lock, license, reset code |
| `lib/printing/` | Receipt picture and printer |
| `lib/backup/` | Backup and restore |
| `lib/ui/` | Theme, shell, shared widgets, one folder per tab |
| `lib/strings.dart` | All Arabic text |
| `tool/` | Owner's tools: make a license, make a reset code |
| `test/` | Same folders as `lib/` |

---

### Task 1: Project and printing test (biggest risk first)

**Files:**
- Create: `pubspec.yaml` (by `flutter create --platforms=windows --project-name salon_desk .`), `assets/fonts/`, `lib/printing/receipt_data.dart`, `lib/printing/receipt_widget.dart`, `lib/printing/receipt_printer.dart`, `lib/printing/print_test_page.dart`, `test/flutter_test_config.dart` (loads the fonts)
- Test: `test/printing/receipt_test.dart`

**Interfaces — Produces:**
- `class ReceiptLine { String name; int amount; }`
- `class ReceiptData { String salonName; Uint8List? logo; String phone; String number; String? replaces; DateTime at; String customer; String? bookingRef; List<ReceiptLine> lines; int discount; int total; String methodLabel; int given; int change; int owed; }`
- `Future<Uint8List> receiptPng(ReceiptData d)` — 576 px wide (80 mm printer, 72 mm print area)
- `abstract class ReceiptPrinter { Future<List<String>> printers(); Future<PrintResult> printPng(Uint8List png, String printer); }`, `enum PrintResult { ok, noPrinter, failed }`
- `class WindowsReceiptPrinter implements ReceiptPrinter` — puts the picture in an 80 mm PDF page and calls `Printing.directPrintPdf`

- [ ] **Step 1:** Create the project, add the packages above, and add fonts from Google Fonts (Lalezar, Tajawal 400/500/700). Set `hooks.user_defines.sqlite3.source: sqlite3mc`.
- [ ] **Step 2: Failing tests**
  - `receipt png is 576 wide and not blank`
  - `receipt order is number, date, customer, items, discount, total, paid, change`
  - `replaced receipt shows "بدل إيصال 0011"`
  - `a missing printer returns PrintResult.noPrinter and does not throw`
- [ ] **Step 3:** Run `flutter test --reporter compact test/printing`. Expected: FAIL, names not found.
- [ ] **Step 4:** Build the widget, picture and printer. `print_test_page.dart` is a small screen with a printer list and a test button.
- [ ] **Step 5:** Run the tests. Expected: PASS. Run `flutter build windows`. Expected: success.
- [ ] **Step 6: Owner check:** print on a real 80 mm printer. Arabic letters joined, nothing cut at the sides, paper ends after the last line. If no printer is available yet, print to "Microsoft Print to PDF", mark this step open and go on. **If the real print is bad**, replace only `WindowsReceiptPrinter` with one that sends ESC/POS picture bytes (`GS v 0`) through the win32 spooler. The interface stays the same.
- [ ] **Step 7:** Commit `feat: project and receipt printing`.

---

### Task 2: Money, work day and windows

**Files:** Create `lib/core/money.dart`, `lib/core/clock.dart`, `lib/core/windows.dart`. Test: `test/core/basics_test.dart`

**Interfaces — Produces:**
- `int? parsePounds(String text)`, `String formatPounds(int piastres)`
- `abstract class Clock { DateTime nowUtc(); }`, `class SystemClock`, `class FakeClock` (settable)
- `String businessDate(DateTime local, {int dayStartMinute = 360})`
- `class BookingWindow { int index; int startMinute; int lengthMinutes; }` — `startMinute` counts from midnight of the work day, so 1 AM is 1500
- `List<BookingWindow> buildWindows({required int open, required int close, required int length})`
- `String windowLabel(BookingWindow w)`, `int? currentWindow(List<BookingWindow> ws, DateTime local, {int dayStartMinute = 360})`

- [ ] **Step 1: Failing tests**

```dart
expect(parsePounds('120'), 12000);
expect(parsePounds('١٢٠'), 12000);
expect(parsePounds('1,200.50'), 120050);
for (final bad in ['', 'abc', '-5', '1.234']) expect(parsePounds(bad), isNull);
expect(formatPounds(120000), '1,200');
expect(formatPounds(12050), '120.50');
expect(businessDate(DateTime(2026, 12, 4, 0, 30)), '2026-12-03');
expect(businessDate(DateTime(2026, 12, 4, 6, 0)), '2026-12-04');
final ws = buildWindows(open: 780, close: 1500, length: 120);
expect(ws.length, 6);
expect(windowLabel(ws[1]), 'من 3 إلى 5');
expect(windowLabel(ws[5]), 'من 11 إلى 1');
expect(currentWindow(ws, DateTime(2026, 12, 4, 0, 30)), 5);
expect(currentWindow(ws, DateTime(2026, 12, 4, 10, 0)), isNull);
```

- [ ] **Step 2:** Run `flutter test --reporter compact test/core`. Expected: FAIL.
- [ ] **Step 3:** Write the functions. **Step 4:** Run again. Expected: PASS. **Step 5:** Commit `feat: money, work day, windows`.

---

### Task 3: Payouts, sale totals and wages

**Files:** Create `lib/core/payout.dart`, `lib/core/sale_math.dart`, `lib/core/wages.dart`. Test: `test/core/pay_test.dart`

**Interfaces — Produces:**
- `sealed class PayRule` with `PercentRule(int pct)` and `SalaryRule(int salary)`, both with value equality; `String toJson()`, `static PayRule fromJson(String)`
- `int shareOf(PayRule rule, int price)` — half piastre rounds up; `SalaryRule` gives 0
- `class SaleTotals { int subtotal, discount, total, change, owed; }`, `SaleTotals totalsOf(List<int> prices, {int discount = 0, required int given})`
- `class WageLine { int carry, base, shares, advances, paid; int get due; }`
- `WageLine wageFor(String month, {required Map<String,int> baseByMonth, required Map<String,int> sharesByMonth, required Map<String,int> advancesByMonth, required Map<String,int> paidByMonth})`

- [ ] **Step 1: Failing tests**

```dart
expect(shareOf(PercentRule(40), 12000), 4800);
expect(shareOf(PercentRule(33), 1050), 347); // 346.5 rounds up
expect(shareOf(SalaryRule(300000), 12000), 0);
for (final r in [PercentRule(40), SalaryRule(300000)]) expect(PayRule.fromJson(r.toJson()), r);
final t = totalsOf([12000, 7000], discount: 2000, given: 20000);
expect([t.total, t.change, t.owed], [17000, 3000, 0]);
expect(totalsOf([1000], discount: 5000, given: 0).total, 0);
// November share cut by 4800 after it was fully paid: December is lower by 4800
final w = wageFor('2026-12', baseByMonth: {'2026-11': 300000, '2026-12': 300000},
  sharesByMonth: {'2026-11': 95200, '2026-12': 50000}, advancesByMonth: {'2026-12': 20000},
  paidByMonth: {'2026-11': 400000});
expect([w.carry, w.due], [-4800, 325200]);
```

`carry` is base + shares − advances − paid over all months before this one. `due` is carry + base + shares − advances − paid.

- [ ] **Step 2:** Run. Expected: FAIL. **Step 3:** Write. **Step 4:** Run. Expected: PASS. **Step 5:** Commit `feat: pay rules and totals`.

---

### Task 4: Encrypted database

**Files:** Create `lib/db/key_store.dart`, `lib/db/tables.dart`, `lib/db/app_db.dart`. Test: `test/db/db_test.dart`

**Interfaces — Produces:**
- `abstract class KeyStore { Future<Uint8List> readOrCreate(String name); Future<void> write(String name, Uint8List key); }`, `class DpapiKeyStore` (win32 `CryptProtectData`, files in the app data folder), `class MemoryKeyStore` for tests
- `class AppDb` (drift): `AppDb.open(File f, Uint8List key)`, `AppDb.memory()`; tenant id filled on every insert; `schemaVersion = 1`

Tables and their own columns (besides the four common ones):

| Table | Columns |
|---|---|
| `settings` | key, value (one row per key) |
| `staff` | kind (`barber`/`worker`), name, role, workHours, weeklyOff (0=Sunday), active, hiredMonth, leftMonth? |
| `staffDays` | staffId, date |
| `payRules` | staffId, fromDate, json (workers always use `SalaryRule`) |
| `services` | name, price? (empty until entered), showInApp, showInBot, sort |
| `products` | name, minQty, buyPrice, sellPrice, active |
| `stockMoves` | productId, qty (+/−), reason, saleId?, date |
| `customers` | name, phone?, whatsappId? |
| `bookings` | ref (unique), customerId, staffId, date, window, serviceIds (json), source, walkIn, status (`open`/`done`/`cancelled`), remindedAt? |
| `sales` | customerId, bookingId? (unique), date, at, discount, total |
| `saleItems` | saleId, kind (`service`/`product`), refId, name, price, staffId?, active |
| `payments` | saleId, date, method (`cash`/`card`/`instapay`/`wallet`), amount (+/−), given |
| `cuts` | saleId, saleItemId (unique), customerId, staffId, serviceId, price, share, ruleJson, date, at, status (`saved`/`cancelled`), edited |
| `cutHistory` | cutId, at, reason, oldJson, newJson |
| `receipts` | number (unique), saleId, replaces?, printedAt? |
| `expenses` | date, name, amount, note? |
| `advances` | staffId, date, amount |
| `salaryPayments` | staffId, month, date, amount |
| `dayCloses` | date, at, expected, counted, difference |
| `auditLog` | at, action, ok |

- [ ] **Step 1: Failing tests**
  - `data survives closing and reopening with the same key`
  - `a wrong key fails to open`
  - `the file bytes contain neither "SQLite format 3" nor a saved customer name`
  - `a failed transaction leaves no rows`
  - `every table has id, tenantId, createdAt, updatedAt`
- [ ] **Step 2:** Run `flutter test --reporter compact test/db`. Expected: FAIL.
- [ ] **Step 3:** Write the tables and run `dart run build_runner build`. Set the key with `PRAGMA key` as the first statement. Turn on WAL and foreign keys.
- [ ] **Step 4:** Run. Expected: PASS. **Step 5:** Commit `feat: encrypted database`.

---

### Task 5: Settings, services, products and staff

**Files:** Create `lib/data/settings_repo.dart`, `lib/data/catalog_repo.dart`, `lib/data/staff_repo.dart`. Test: `test/data/setup_test.dart`

**Interfaces — Produces:**
- `class SalonSettings { String tenantId, name, phone, theme, edition, printer; Uint8List? logo; int capacity, openMinute, closeMinute, windowLength, daysAhead, dayStartMinute, openingCash; }`
- `SettingsRepo`: `Future<SalonSettings> load()`, `Future<void> save(SalonSettings)`, `Stream<SalonSettings> watch()`
- `CatalogRepo`: `watchServices({bool shownInApp = false})`, `Future<SaveServiceResult> saveService(Service s)` (`enum SaveServiceResult { ok, noName, needsPrice }`), `watchProducts()` (with `qty` = sum of moves), `saveProduct(Product)`, `addStock(String productId, int qty)` (also saves an expense of qty × buyPrice)
- `StaffRepo`: `watch(kind)`, `add(...)`, `update(...)`, `Future<RemoveResult> remove(String id)`, `setOff(String id, String date, bool off)`, `bool isOff(Staff s, String date)`, `setPayRule(String id, PayRule r)`, `PayRule ruleOn(String id, String date)`, `Map<String,int> baseByMonth(String id)`
- `enum RemoveResult { ok, hasBookings, lastBarber }`

- [ ] **Step 1: Failing tests**
  - `defaults: capacity 3, 780 to 1500, 120 minutes, 7 days ahead, day starts 360, opening cash 50000`
  - `removing a barber with a future open booking returns hasBookings`
  - `removing the only barber returns lastBarber`
  - `a new pay rule applies from today and old dates keep the old rule`
  - `baseByMonth is 0 for a PercentRule barber; a barber changed from salary to percentage during a month has base 0 for that month`
  - `baseByMonth keeps the old salary for past months after a change, and starts at hiredMonth`
  - `a new database has the 8 default services from spec section 10, in that order, all with no price and both switches off`
  - `a service with no price cannot have showInApp or showInBot on (needsPrice)`
  - `watchServices(shownInApp: true) skips hidden services; watchServices() lists all`
  - `addStock(10) raises qty by 10 and adds one expense`
- [ ] **Step 2:** Run. FAIL. **Step 3:** Write. A month's base is the rule active on its last day, or today for this month. **Step 4:** PASS. **Step 5:** Commit `feat: settings, catalog, staff`.

---

### Task 6: Admin password lock

**Files:** Create `lib/security/admin_lock.dart`. Test: `test/security/admin_lock_test.dart`

**Interfaces — Produces:**
- `class AdminLock(AppDb db, Clock clock)`: `setPassword(String)`, `Future<UnlockResult> unlock(String password, {required String action, String? scope})`, `bool isOpen(String scope)`, `touch(String scope)`, `close(String scope)`
- `sealed class UnlockResult`: `Unlocked`, `WrongPassword(int left)`, `LockedOut(int minutes)`
- Scopes: `cuts`, `money`, `settings`, `staff`

- [ ] **Step 1: Failing tests**
  - `stored value is a salted Argon2id hash and not the password`
  - `5 wrong tries return LockedOut(10), also after the app restarts`
  - `the right password during lockout is still refused; it works after 10 minutes`
  - `after moving the PC clock back one hour during lockout, the password is still refused and LockedOut never shows more than 10 minutes`
  - `an open scope closes after 5 minutes without touch`
  - `close("cuts") locks it again`
  - `every try, right or wrong, adds one auditLog row with the action`
  - `a password shorter than 4 characters is refused`
- [ ] **Step 2:** Run. FAIL. **Step 3:** Write, with Argon2id memory 19 MB, 2 rounds, 1 lane, off the UI thread. **Step 4:** PASS. **Step 5:** Commit `feat: admin lock`.

---

### Task 7: Bookings

**Files:** Create `lib/data/customer_repo.dart`, `lib/data/booking_repo.dart`. Test: `test/data/booking_test.dart`

**Interfaces — Produces:**
- `CustomerRepo.findOrCreate({required String name, String? phone})` — the same phone gives the same customer; no phone always makes a new one
- `BookingRepo`: `watchDay(String date)`, `int count(staffId, date, window)` (open + done), `Future<BookResult> book({customerName, phone, staffId, date, window, serviceIds, walkIn, bool allowExtra = false})`, `move(id, {staffId, date, window, allowExtra})`, `cancel(id)`, `List<Clash> clashes(String fromDate)`
- `sealed class BookResult`: `Booked(Booking)`, `Full(int count, int capacity)`, `BarberOff`, `Invalid(String message)`

- [ ] **Step 1: Failing tests**
  - `4th booking returns Full(3, 3); with allowExtra it is Booked and clashes() lists 4 of 3`
  - `a done booking still uses a place; a cancelled one does not`
  - `booking on a weekly day off or a marked day off returns BarberOff, even with allowExtra`
  - `at 12:30 AM the default date is the day before and window 5 is bookable`
  - `moving inside the same window is never Full`
  - `empty name, no services, or more than daysAhead returns Invalid`
  - `two bookings whose random refs clash both save with different BK- numbers`
- [ ] **Step 2:** Run. FAIL. **Step 3:** Write. **Step 4:** PASS. **Step 5:** Commit `feat: bookings`.

---

### Task 8: Payment

**Files:** Create `lib/data/sale_repo.dart`. Test: `test/data/sale_test.dart`

**Interfaces — Produces:**
- `class CartItem { String kind, refId, name; int price; String? staffId; }`
- `SaleRepo.pay({required String requestId, String? bookingId, required String customerName, String? phone, required List<CartItem> items, required int discount, required String method, required int given}) → Future<PaidSale>` — `requestId` is made once when the payment screen opens and becomes the sale's id
- `class PaidSale { String saleId; String receiptNumber; bool clockWentBack; }`
- `SaleRepo.receipt(String receiptId) → Future<ReceiptData>`, `markPrinted(String receiptId)`

- [ ] **Step 1: Failing tests**
  - `2 services + 1 product make 1 sale, 2 cuts, 1 stock move of −1, 1 payment, 1 receipt, and the booking is done`
  - `calling pay twice with the same requestId makes one sale and returns the same number`
  - `an error thrown after the cuts are written leaves no sale, cut, payment, stock move or receipt`
  - `receipt numbers are 0001, 0002 … and 9999 is followed by 10000`
  - `price 12000 with discount 2000 at 40% saves share 4800`
  - `each cut holds a copy of the barber's rule; changing the rule later does not change it`
  - `an empty cart, or given less than total, is refused` (a receipt shows money still owed only after a cut edit, Task 9)
  - `when the PC clock is earlier than the last sale, clockWentBack is true and the number still goes up`
  - `a sale at 12:30 AM has the day before as its date`
- [ ] **Step 2:** Run. FAIL. **Step 3:** Write as one transaction. The receipt counter is a `settings` row raised in it. **Step 4:** PASS. **Step 5:** Commit `feat: payment`.

---

### Task 9: Cuts list, edit and cancel

**Files:** Create `lib/data/cut_repo.dart`. Test: `test/data/cut_test.dart`

**Interfaces — Produces:**
- `class CutFilter { String? fromDate, toDate, staffId, serviceId, method, status, search; int? minPrice, maxPrice; }`
- `enum CutSort { date, time, customer, barber, service, price, share, method, receipt }`
- `CutRepo`: `watch(CutFilter, CutSort, {bool ascending})`, `CutTotals totals(CutFilter)` (count, income, shares, salon), `EditPreview preview(String id, CutEdit e)`, `Future<EditResult> edit(String id, CutEdit e, {required String reason, required bool settled, required bool newReceipt})`, `cancel(String id, {required String reason})`, `history(String id)`, `refundProduct(String saleItemId, {required String reason})`
- `class CutEdit { String customerName, staffId, serviceId, date, method; int price, minuteOfDay; }`
- `class EditPreview { List<FieldChange> changes; int totalDiff, shareDiff; }`
- `sealed class EditResult`: `Edited(String? newReceiptNumber)`, `NotEdited(String message)`
- `EditResult.NotEdited` covers: no reason (under 3 letters), no change, cancelled cut, bad price or time

- [ ] **Step 1: Failing tests**
  - `filters combine; search finds by customer or receipt number; totals follow the filters and skip cancelled cuts`
  - `each CutSort works in both directions`
  - `price 15000 to 20000 settled: share follows the copied rule, one payment of +5000 dated today, history holds old and new`
  - `same edit not settled: no payment, receipt shows owed 5000`
  - `changing the barber uses the new barber's rule from today and stores it in the cut`
  - `changing cash to card adds −amount cash and +amount card dated today; old rows are unchanged`
  - `newReceipt gives a new number whose replaces is the old number`
  - `cancel: status cancelled, refund payment dated today, sale total lower, row still listed`
  - `cancelling a cut in a discounted sale refunds old total minus new total and never goes below 0`
  - `refunding a product returns 1 to stock, adds a refund payment dated today and lowers the sale total; a second refund of it is refused`
  - `each NotEdited case changes nothing`
- [ ] **Step 2:** Run. FAIL. **Step 3:** Write. **Step 4:** PASS. **Step 5:** Commit `feat: cuts`.

---

### Task 10: Money

**Files:** Create `lib/data/money_repo.dart`. Test: `test/data/money_test.dart`

**Interfaces — Produces:**
- `MoneyRepo`: `DaySummary day(String date)` (income by method, expenses, per barber count/income/share), `Drawer drawer(String date)` (opening, cash, expenses, advances, salaries, expected), `addExpense(...)`, `Future<bool> editExpense(...)`, `addAdvance(staffId, amount)`, `WageLine wage(staffId, month)`, `paySalary(staffId, month) → Future<SalarySlip>`, `closeDay(int counted) → Future<DayClose>`

- [ ] **Step 1: Failing tests**
  - `drawer = 50000 + cash − expenses − advances − salaries; card, InstaPay and wallet are not in it`
  - `closing with a wrong count saves the difference`
  - `editExpense on a closed day returns false and changes nothing`
  - `an old cut edited after its day closed changes today's drawer and not that day's`
  - `after paySalary the due is 0; cancelling an already paid cut makes the due negative by its share`
  - `paying when due is 0 or less is refused`
  - `a sale after closing is allowed and the day can be closed again`
  - `closing at 12:40 AM closes the day before`
- [ ] **Step 2:** Run. FAIL. **Step 3:** Write. **Step 4:** PASS. **Step 5:** Commit `feat: money`.

---

### Task 11: Theme, shell and password dialog

**Files:** Create `lib/strings.dart`, `lib/ui/theme.dart`, `lib/ui/app.dart`, `lib/ui/shell.dart`, `lib/ui/widgets/` (`sign_button.dart`, `field.dart`, `dialog_frame.dart`, `toast.dart`, `lock_dialog.dart`, `data_grid.dart`), `lib/main.dart`, `test/ui/helpers.dart`. Test: `test/ui/shell_test.dart`

**Interfaces — Produces:**
- `class SignTheme` with the 17 color names in the mockup's `TK` list; `SignTheme.of(String name)`
- `Future<bool> askAdmin(BuildContext c, {required String action, String? scope})`
- `class SignButton { label, icon, kind: main|dark|soft|outline, onPressed }`, plus `Field`, `DialogFrame`, `showToast`
- `AppShell` with tabs الحجوزات, القصات, الفريق, الحسابات and a settings icon beside the salon name
- Test helper `pumpApp(tester, {Size size, String theme, FakeClock clock})` with a memory database and sample data

- [ ] **Step 1: Failing tests**
  - `shell has no overflow at 1366×768 and 1440×900 in all 4 themes`
  - `text pairs in every theme have contrast of at least 4.5`
  - `القصات asks for the password; Esc closes the dialog and the tab does not open`
  - `leaving القصات and coming back asks again; 5 idle minutes returns to الحجوزات`
  - `no WhatsApp tab in either edition (project 3)`
  - `a second app window is not opened; the first comes to the front` (named Windows mutex, checked by hand on the built app)
- [ ] **Step 2:** Run `flutter test --reporter compact test/ui`. FAIL. **Step 3:** Write. **Step 4:** PASS. **Step 5:** Commit `feat: shell and themes`.

---

### Task 12: Bookings screen

**Files:** Create `lib/ui/bookings/` (`bookings_screen.dart`, `booking_dialog.dart`, `booking_details.dart`). Test: `test/ui/bookings_test.dart`

**Interfaces — Consumes:** `BookingRepo`, `StaffRepo`, `SettingsRepo` (Tasks 5 and 7). **Produces:** `BookingsScreen({required void Function(Booking) onPay})`

- [ ] **Step 1: Failing tests** (words as in the mockup)
  - `a full window shows "الموعد كامل. لو حجزت هيبقى زيادة عن العدد." then "احجز برضه" saves it`
  - `a clash shows the red strip "حجز زيادة" with "4 من 3"`
  - `cancel asks first; after it the place is free`
  - `at 12:30 AM the screen shows yesterday's date and window من 11 إلى 1`
  - `a service with showInApp off is not in the new booking window; a booking that already has it still shows its name`
  - `with no visible service the window says "ضيف خدمة من الإعدادات الأول."`
  - `names of 40 letters and 6 barbers do not overflow at both sizes`
- [ ] **Step 2:** FAIL. **Step 3:** Write. **Step 4:** PASS. **Step 5:** Commit `feat: bookings screen`.

---

### Task 13: Payment screen and receipt

**Files:** Create `lib/ui/pay/` (`pay_screen.dart`, `item_picker.dart`, `receipt_view.dart`). Test: `test/ui/pay_test.dart`

**Interfaces — Consumes:** `SaleRepo` (8), `ReceiptPrinter` and `receiptPng` (1), `askAdmin` (11). **Produces:** `PayScreen({Booking? booking})`, `showReceipt(context, receiptId)`

- [ ] **Step 1: Failing tests**
  - `discount asks for the password; a wrong password leaves the discount at 0`
  - `pressing "تم واطبع الإيصال" twice quickly makes one sale`
  - `a printer that fails shows "الإيصال ماتطبعش. القصة اتحفظت." and a button to print again; the sale is saved`
  - `given 200 for 170 shows change 30`
  - `a product with no stock cannot be picked`
  - `a hidden service is not in the picker, but a booking that has it opens with it and can be paid`
  - `barber can be changed for each service`
- [ ] **Step 2:** FAIL. **Step 3:** Write. **Step 4:** PASS. **Step 5:** Commit `feat: payment screen`.

---

### Task 14: Cuts and staff screens

**Files:** Create `lib/ui/cuts/` (`cuts_screen.dart`, `cut_edit_screen.dart`), `lib/ui/staff/` (`staff_screen.dart`, `record_screen.dart`, `pay_setup_screen.dart`, `staff_form.dart`). Test: `test/ui/cuts_test.dart`, `test/ui/staff_test.dart`

**Interfaces — Consumes:** `CutRepo` (9), `StaffRepo` (5), `MoneyRepo.wage` (10), `askAdmin` (11), `PayScreen` (13)

- [ ] **Step 1: Failing tests**
  - `edit shows old and new values before saving; saving without a reason shows "اكتب سبب التعديل."`
  - `"شوف الإيصال" lists the sale's products, each with a refund button that needs a reason`
  - `a cancelled cut opens view only`
  - `"قصة جديدة" opens PayScreen with no booking`
  - `1,000 cuts scroll and only visible rows are built`
  - `staff screen without the password shows no count, share or salary for anyone`
  - `marking off today needs no password and warns about open bookings`
  - `record lists cut, customer, service, price, share, receipt, advances and what is owed, and prints`
  - `pay setup saves a percentage or a salary; percent over 100 and a negative salary are refused`
  - `a salaried barber's record shows cut count and salary, with share 0 for each cut`
  - `a removed barber's old cuts still show their name`
- [ ] **Step 2:** FAIL. **Step 3:** Write. **Step 4:** PASS. **Step 5:** Commit `feat: cuts and staff screens`.

---

### Task 15: Money and settings screens

**Files:** Create `lib/ui/money/` (`today_tab.dart`, `expenses_tab.dart`, `salaries_tab.dart`, `stock_tab.dart`, `close_day_dialog.dart`), `lib/ui/settings/settings_screen.dart`. Test: `test/ui/money_test.dart`, `test/ui/settings_test.dart`

**Interfaces — Consumes:** `MoneyRepo` (10), `CatalogRepo`, `SettingsRepo` (5), `AdminLock` (6), `ReceiptPrinter` (1)

- [ ] **Step 1: Failing tests**
  - `today's numbers equal MoneyRepo.day and drawer`
  - `"اصرف واطبع" asks first, saves, then prints a slip`
  - `low stock shows "محتاج تشتري"`
  - `close day shows the expected cash and saves the difference`
  - `settings change name, logo, phone, theme, prices, hours, places, printer and password; the password log is listed`
  - `turning on a service with no price opens a price dialog; cancelling it leaves the service off; saving it turns the service on`
  - `admin adds a service with a name and price, and turns "يظهر في الحجز" on and off`
  - `"يظهر في البوت" shows only in the Online edition`
  - `lowering places below existing bookings is allowed and shows the clash strip`
  - `hours that make less than 1 window are refused`
- [ ] **Step 2:** FAIL. **Step 3:** Write. **Step 4:** PASS. **Step 5:** Commit `feat: money and settings screens`.

---

### Task 16: License, setup and password reset

**Files:** Create `lib/security/license.dart`, `lib/security/reset_code.dart`, `lib/ui/setup/setup_flow.dart`, `lib/ui/setup/license_screen.dart`, `tool/make_keys.dart`, `tool/make_license.dart`, `tool/make_reset.dart`. Test: `test/security/license_test.dart`, `test/ui/setup_test.dart`

**Interfaces — Produces:**
- `class License { String tenantId, salonName, edition, machineId; DateTime issued; }`, `Future<LicenseCheck> checkLicense(File f, String machineId)`, `enum LicenseCheck { ok, missing, wrongPc, broken }`
- `String machineId()` — SHA-256 of Windows `MachineGuid`, first 16 hex letters
- `ResetCode`: the app shows a random challenge; `make_reset.dart` signs challenge + machine id; the owner sends the code and staff paste it

The private key stays in a file outside the repo. Only the public key is in the app (Ed25519).

- [ ] **Step 1: Failing tests**
  - `a good license is ok; one changed letter is broken; another PC's is wrongPc`
  - `without a license only the license screen opens, and it shows the PC's number to copy`
  - `a reset code works once, only on its PC, and only for the shown challenge`
  - `setup lists the 8 default services all off, asks the price of each one turned on, and saves name, logo, theme, hours, staff, services, prices, printer, password and backup folder, then opens الحجوزات`
  - `closing the app in the middle of setup starts again at the same step`
- [ ] **Step 2:** FAIL. **Step 3:** Write. `make_keys.dart` refuses to overwrite an existing key. Add `*.key` to `desktop/.gitignore`. **Step 4:** PASS. **Step 5:** Commit `feat: license and setup`.

---

### Task 17: Backup and restore

**Files:** Create `lib/backup/backup_service.dart`, `lib/ui/settings/backup_panel.dart`. Test: `test/backup/backup_test.dart`

**Interfaces — Produces:**
- `BackupService`: `String newRecoveryCode()` (20 letters and digits, no 0/O/1/I), `Future<BackupResult> backupNow()`, `startDaily()`, `DateTime? lastGood`, `Future<RestoreResult> restore(File f, String code)`

A backup is a full copy of the database locked with a key made from the recovery code (Argon2id). It keeps the last 30 files. It runs once each work day and before every update. The code is shown and printed once during setup.

- [ ] **Step 1: Failing tests**
  - `backup then restore into a new key store gives the same sales, cuts and settings`
  - `a wrong code, a cut-off file, or a newer schema is refused and current data stays untouched`
  - `restore first saves a copy of the current data`
  - `a missing or full backup folder does not stop a sale, and the screen shows the last good backup date`
  - `a backup made during a sale holds either all of that sale or none of it`
  - `the 31st backup removes only the oldest, and never a file the app did not make`
- [ ] **Step 2:** FAIL. **Step 3:** Write: `VACUUM INTO` a temp file, change its key with `PRAGMA rekey`, open it to check it, then rename into place. **Step 4:** PASS. **Step 5:** Commit `feat: backup and restore`.

---

### Task 18: Installer and full check

**Files:** Modify `pubspec.yaml` (msix settings). Create `README.md` (for the owner: build, license, setup, reset, restore), `integration_test/full_day_test.dart`

- [ ] **Step 1:** Write `full_day_test.dart`: setup, book 3, pay 3 with different methods and one discount, edit one cut, cancel one, add an expense and an advance, pay a salary, close the day, back up, restore. Check after each step that drawer, shares and totals match numbers worked out by hand in the test.
- [ ] **Step 2:** Run `flutter test integration_test -d windows`. Expected: PASS.
- [ ] **Step 3:** Run `flutter test --reporter compact` and `flutter analyze`. Expected: all pass, no issues.
- [ ] **Step 4:** Run `dart run msix:create`, signed with the owner's certificate. Until the owner has one, use a test certificate. Install, run, then install a newer version over it. Expected: data still there and a backup made first.
- [ ] **Step 5:** Take a screenshot of every screen at both sizes and compare with the mockup. Fix differences.
- [ ] **Step 6:** Turn off the internet and repeat a booking, a payment and a password action. Expected: all work.
- [ ] **Step 7:** Commit `feat: installer and full check`.

## Needed from the owner

| What | Needed by |
|---|---|
| A real 80 mm printer to test on | Task 1 (work can go on without it) |
| Product name | Task 18 |
| A signing certificate (a free self-made one works, since the owner does every setup) | Task 18 |

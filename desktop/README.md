# Maqas (مقص)

This file is for the owner. It says how to build the app, make a license for a
customer, set up a customer's PC, and what to do when something goes wrong.

The product name is "Maqas", decided by the owner. It is used in
`pubspec.yaml` (the `msix_config` block), the window title and the data folder.

## What the app is

A Windows program for a barber salon. It runs on one PC, with no internet:
bookings, payments and receipts, the cash drawer, barber shares and salaries,
and backups. All words on screen are Arabic, right to left. Money is kept in
whole piastres, and nothing is ever deleted: a change or a cancel adds new rows
and keeps the old ones.

All data is in one encrypted file on the PC. The key is locked to that Windows
user by Windows itself.

## Where the data is

In the user's profile folder: `C:\Users\<name>\Maqas` (the database
`salon.db`, the key file and `license.json`). It is deliberately NOT under
`AppData`: Microsoft says a packaged (msix) program has its new files under
`AppData\Local` and `AppData\Roaming` redirected into a private space that
Windows removes when the program is uninstalled
(learn.microsoft.com, "Understanding how packaged desktop apps run on
Windows"). Files elsewhere, like the profile folder, are written for real.
Backups must go somewhere else: the setup refuses a backup folder inside
`AppData` or inside `Maqas`. Use a USB stick or another drive.

Development builds before the first release kept their data in
`%LOCALAPPDATA%\SalonDesk`. That data is NOT carried over and not touched: a
new build starts in the new folder and shows the license screen, as on a new
PC. Restore a backup if old test data is needed.

## Build the app

**Step 0, before any build for a customer:**
`dart run tool/check_release.dart C:\path\build_defines.json` must print
"Release check passed". It fails while the throw-away license key is still in
`lib/security/public_key.dart`, while `publisher_display_name` in
`pubspec.yaml` is still the placeholder (the product name "Maqas" and its
identity `Maqas.Desk` are decided), or when the defines file has no contact
line (below). Without the path it still runs but prints a warning that the
contact was not checked. It only reads the project and that file; no private
key is ever involved, and the contact is never printed.

**The owner's contact is built into the program.** The repo is public, so the
phone number and e-mail are NOT in the code. Make a JSON file OUTSIDE the
repo (for example `C:\path\build_defines.json`) with one entry, the lines
joined by `\\n` (two backslashes and n; at most 4 lines of at most 200
characters). Do NOT use a single `\n`: that is a real line break in JSON and
`flutter build windows` fails on it (the release check says so):

    {"MAQAS_CONTACT": "Your name 0100 000 0000\\nyou@example.com"}

(Those are placeholders: write your own.) The program shows these lines as
plain text under the PC number on the license screen (so a customer knows who
to call for a license), and at the bottom of the settings under "عن مقص".
A build without the define shows no contact at all.

You need Flutter and Visual Studio with the "Desktop development with C++"
part, on Windows.

1. Open a terminal in the `desktop` folder.
2. `flutter pub get`
3. `flutter test --reporter compact` and `flutter analyze` must both be clean.
4. `flutter build windows --dart-define-from-file=C:\path\build_defines.json`
   makes the program in `build\windows\x64\runner\Release`.

Before a real build, put in your own license key (see "License" below). The key
that is in the code now is a throw-away one: no license can be made for it.

## Build the installer (normal setup .exe)

This is the installer to give customers now. It is a normal `Maqas-Setup.exe`
(Inno Setup): double-click, Next, Next, done. No certificate has to be
trusted on the customer PC. It installs per user (no administrator password),
adds a Start menu entry and an optional desktop shortcut, and carries the
Visual C++ runtime dlls so a clean PC can run it.

**Data is safe:** the customer's data is in `%USERPROFILE%\Maqas`. The setup
script never lists that folder, so uninstalling or updating removes only the
program folder (`installer\maqas.iss` says so at the top; do not add a delete
line for it).

**Not signed yet:** the first time a customer runs the setup, Windows
SmartScreen may show "Windows protected your PC". Click "More info", then
"Run anyway". A code-signing certificate removes that warning; it is a later
step and changes only one line in `installer\maqas.iss`.

Needs Inno Setup 6 (free, https://jrsoftware.org/isdl.php, or
`winget install JRSoftware.InnoSetup`). Then, in the `desktop` folder:

    powershell -File tool\build_installer.ps1 -Defines C:\Users\user\SalonDeskKeys\build_defines.json

It runs the release check, builds the app with the contact compiled in, copies
the runtime dlls, and compiles the setup. The result is
`installer\Output\Maqas-Setup.exe` (git ignores it). For a new version, raise
`version` in `pubspec.yaml` and `appVersion` in `lib/backup/backup_service.dart`.

Test it on a PC (or the same PC): install, start, make a license (see
"License"), add some data, uninstall, check that `%USERPROFILE%\Maqas` is
still there with `salon.db`, install again and see the data.

## Free build (no license from you)

A second setup, `Maqas-Free-Setup.exe`, that starts without any license file:

    powershell -File tool\build_installer.ps1 -Defines C:\Users\user\SalonDeskKeys\build_defines.json -Free

It is the same program built with `--dart-define=MAQAS_FREE=true`. It runs the
offline edition only (no bot), the license screen never shows, and the salon
id is `free-<PC number>`. Everything else (setup, admin password, backups,
recovery code) works the same. A real signed `license.json`, if one is in the
data folder, still wins over the free mode.

Things to know:

- **The repo is public**, so anyone can build the free mode themselves; the
  license only protects what you hand out. If you want the license to mean
  something, the repo must be private.
- **Moving a free salon to a paid license later:** make its license with the
  tenant `free-<PC number>` (not `new`), or the old database will not open.
  The free build does not show the PC number yet; get it from the license
  screen of a normal build on that PC (install the normal setup over it with
  no license file there, and the screen shows the number).
- Keep the two setups apart by name; they install over each other (same
  product id), so the last one installed decides the mode.
- Test it without touching real data: run the exe with `USERPROFILE` set to a
  throw-away folder.

## Alternative: MSIX package (not used now)

The MSIX route needs a signing certificate that every customer PC must trust,
so it is set aside until a real certificate exists. The notes stay here in case
it comes back. You need the signing certificate (a `.pfx` file) and the
Windows SDK (it has the `signtool` program). The certificate is yours: keep it
outside the project folder. Git ignores `*.pfx`, `*.cer`, `*.key` and
`*.msix`, but do not rely on that: never copy them into the project.

1. In `pubspec.yaml`, block `msix_config`, `publisher_display_name` is
   "Ahmed Eisa" and `publisher` is `CN=Ahmed Eisa`. The certificate subject
   must be exactly `CN=Ahmed Eisa`
   (`New-SelfSignedCertificate -Subject "CN=Ahmed Eisa" ...`), or Windows
   refuses the installer.
2. First build the program with the contact (see "Build the app", step 4):

       flutter build windows --dart-define-from-file=C:\path\build_defines.json

   Then run the packager with `--build-windows false`, so it uses that build
   and does NOT run `flutter build windows` again (a second build without the
   define would drop the contact). I checked msix 3.18.0 (pub cache): its
   README lists `--build-windows <true/false>` ("If false, don't run the build
   command flutter build windows", default true), and its changelog says
   `--build-windows false`. The part after `--certificate-password` is the
   password of your certificate, typed by you each time; do not write it into
   any file:

       dart run msix:create --build-windows false --certificate-path C:\keys\owner.pfx --certificate-password <password> --install-certificate false

3. The installer is `build\windows\x64\runner\Release\salon_desk.msix`.
4. For a new version, raise `version` and `msix_version` in `pubspec.yaml`
   (for example `0.1.1+2` and `0.1.1.0`) and also `appVersion` in
   `lib/backup/backup_service.dart` (same text as `version`). The app makes a
   backup the first time it starts with a different `appVersion`.

The app asks Windows for no special rights (no internet, no devices). The
installer only lists "run as a normal desktop program".

## License

Every PC needs a license file made by you. Nothing here is done by the app
itself, and the private key never goes to a customer.

**Once, before the first real build:**

1. `dart run tool/make_keys.dart C:\keys\salon.key`
2. It prints a public key. Paste it into `lib/security/public_key.dart`
   (the `licensePublicKeyBase64` line), then build.
3. Back up `C:\keys\salon.key` in two places. Without it no license and no
   password reset code can ever be made again. **Never commit it, never send
   it, never put it in the project folder.**

**For each customer PC:**

1. Start the app on that PC. The license screen shows the PC number (16
   letters and digits).
2. Run `dart run tool/make_license.dart C:\keys\salon.key new "Salon name" offline <PC number> license.json`
   (use the word `new` for a new salon). To bring an old salon to a new PC, use
   its old tenant id instead of `new`, or the old data will not open.
3. On the PC, choose `license.json` on the license screen. One file works on
   that one PC only.

## Set up a customer PC

1. Install the app (see "Install" below).
2. Start it and give the license (above).
3. Go through the setup screens: salon name and look, opening hours, barbers
   and their pay (a percentage or a fixed monthly salary), services and prices,
   printer, admin password, backup folder.
4. At the last step the app shows the **recovery code** once. Print it with the
   slip button. Tell the customer: keep this paper in a safe place. It is the
   only way to open the backups on another PC, and it is never shown again.
5. Make a first backup with the button, and check the file is in the folder.
6. Print a test receipt on the real printer from the first sale.

Install on the customer PC (you do this yourself, as you do every setup): the
installer is signed with your own certificate, so Windows must trust it first.
Import the certificate (the `.cer` file, never the `.pfx`) into "Trusted
People" for this PC as an administrator, then double-click the `.msix`.

## Forgotten admin password

The password stops the staff from changing or cancelling money. If the
customer forgets it:

1. At the password box the customer chooses "نسيت كلمة السر". The screen shows a
   request number (groups of letters). Keep that screen open.
2. The customer reads you the request number and the PC number (the license
   screen shows it).
3. Run `dart run tool/make_reset.dart C:\keys\salon.key <request number> <PC number>`
   and send the printed code.
4. The customer types the code and a new password. The code works once, on that
   PC, for that request only. If the screen was closed, the request number
   changes and you need a new code.

## Backup and restore

- The app makes a backup every day by itself, and also the first time it starts
  after an update. The newest 30 are kept. The file ends in `.sbk` and is
  locked with the recovery code.
- A manual backup: Settings, then the backup section, then "اعمل نسخة دلوقتي".
- If the folder is a USB stick and it is out, the app says so. Put it back.
  If the stick comes back with another drive letter, choose the folder again
  in the backup section ("غيّر فولدر النسخ", it asks the admin password). The same
  rules as in setup apply: not inside `AppData` or `Maqas`.
- Without any password, a small strip at the top of the app says when the last
  good backup is older than 2 work days or the last try failed. It never
  blocks work.
- **Restore** (a new PC, or bad data): install the app, give the license
  (the same salon: the license must carry the old tenant id), then in the
  backup section choose "استرجع من نسخة", pick the `.sbk` file and type the
  recovery code. The warning shows the date of the backup: everything made
  after that date is lost, salaries and advances paid included, and the admin
  password goes back to the one of that backup. Receipt numbers never go back
  (the counter keeps the higher of the two). The app first saves a copy of
  what is on the PC, then replaces the data and asks to be started again. A wrong code, a damaged
  file, a newer file or another salon's file is refused and changes nothing.
- **The data will not open** (new Windows password, new PC, damaged file):
  the start-failed screen has a "restore from a backup" button. No admin
  password is possible there, so it asks a plain confirm that names what is
  replaced. The old file is set aside, never deleted. On a new PC the first
  setup screen also offers "restore from a backup" and, on success, skips the
  rest of setup.
- If the customer lost the recovery code but the old PC still works: in the
  backup section make a new recovery code. Old backups still need the old
  code, so make a new backup right after and keep the new paper.
- Lost PC and lost code: the backups cannot be opened. Say this clearly when
  you hand over the paper.

## Updates

1. Build the new installer with a higher version (see "Build the installer").
2. Install it over the old one (double-click). Windows keeps the data.
3. At the first start the app makes a backup before anything else is done, if
   a backup folder is set up. Check that a new `.sbk` file appeared.
4. The app refuses a data file made by a NEWER version than itself, and says
   so. Never install an older version over a newer one.
5. The data is in `C:\Users\<name>\Maqas`, outside the program's own
   space, so an uninstall, Repair or Reset of the app should not remove it
   (see "Where the data is"). Check this by hand once: step 1 below.

**Database layout changes (schema 2 and later):** before the database is
opened, the app reads the stored schema version without changing it. If it is
older than the app's, it copies `salon.db` aside first, as
`salon-before-update-vA-to-vB-TIME.db` in the same folder. These copies are
never rotated away. The database is not opened if that copy fails.

## Before the first sale to a customer

These checks need a person and a real PC, so they are done by hand. Tick each
one. The automatic checks (`flutter test`, `flutter analyze` and
`flutter test integration_test -d windows`) already pass; they do not replace
these.

1. Data survives removal (do this first). Build the installer as above,
   signed with your certificate. Install it on a clean test PC (certificate
   trusted first). Start it, give the license, finish setup and make one
   booking. Then in Windows Settings, Apps, find the app, Advanced options:
   press Repair, then Reset, then uninstall it, then install it again. After
   each of these: `C:\Users\<name>\Maqas\salon.db` is still there, and
   the app opens with the booking in it. If any of these loses data, stop and
   tell the developer before any customer install.
2. Enter more data: 2 barbers, 3 bookings, 3 payments (cash, card, one with a
   discount), make a backup. The backup folder must be a USB stick or another
   drive; try a folder inside `AppData` and check the setup refuses it.
3. Build a newer version (raise the version numbers) and install it over the
   old one. Check: the app starts, all the data is still there, and a new
   `.sbk` backup file was made first.
4. Try to install the old version over the newer one. Windows should refuse. If
   it does not, the app must show the "newer file" message and not change data.
5. Take a screenshot of every screen at the small and the large window size
   (1366 by 768 and 1920 by 1080) and compare each with `mockup/index.html`:
   bookings, pay, cuts list, money, staff, settings, setup, license, lock,
   forgotten password, backup, receipt. Note every difference and fix it.
6. Turn the internet off (unplug or airplane mode). Make a booking, take a
   payment, change the admin password with a reset code. All must work.
7. Print a receipt, a day slip and a salary slip on the real 80 mm
   printer. Check the Arabic is the right way round, not cut at the sides,
   and the paper cuts where it should.
8. Restore a backup on a second PC with the recovery code. The data must match.

## Needed from the owner

| What | Why | State |
|---|---|---|
| Product name | Shown in the installer and the window; `display_name` and `identity_name` in `pubspec.yaml` | Decided: "Maqas", identity `Maqas.Desk`. It cannot change after the first customer install: changing `identity_name` later makes a different app with no upgrade path |
| Publisher name | `publisher_display_name` and `publisher` in `pubspec.yaml` | Decided: Ahmed Eisa (certificate subject `CN=Ahmed Eisa`) |
| Signing certificate (`.pfx`) | Signs the installer. A self-made one works, since you do every setup | Needs the owner |
| Real 80 mm printer | The by-hand printer check (step 7 above) | Needs the owner |
| Real license key | Run `make_keys` once and paste the public key into `lib/security/public_key.dart` | Needs the owner |

### Decisions already taken by the owner

- **Cancelling one line of a discounted sale splits the discount.** Two 100
  cuts with 50 off, cancel one: the cut left costs 75 and 75 is paid back, not
  100. The discount is shared by line price (rounded down to a whole piastre,
  the same whatever the order of cancels). The barber's share is always on the
  price before discount and does not change. No payment row is ever changed;
  a refund is a new negative row.
- **Both totals are shown.** The cuts screen shows the income and "للصالون"
  before the discount and after it, side by side.
- **Hours and booking windows cannot change while an open booking is still to
  come** (done and cancelled ones do not count). A closing time past the start
  of the next work day (6:00) is refused.
- **License binding:** the license is tied to the PC by its Windows
  MachineGuid.
- **Data folder:** `%USERPROFILE%\Maqas` (see "Where the data is").
- **The database is a SQLite (SQL) file**, so a later move to an online
  database is possible.

## For developers

The automatic whole-day check is `integration_test/full_day_test.dart`: setup,
three bookings, three payments (cash, card, instapay, one discount), an edit,
a cancel, an expense, an advance, salaries, closing the day, a backup and a
restore, with every expected number worked out by hand in the file. Run it with
`flutter test integration_test -d windows` (it opens the app window for a few
seconds). Its backup uses a cheap key cost on purpose.

## Logo

Yellow scissors on a cobalt tile (the app's own colors). Files in `assets/brand`:
`maqas-icon.svg` (master), `maqas-icon-512.png`, `maqas-logo.png` (icon + مقص +
MAQAS, for light backgrounds). The Windows icon is
`windows/runner/resources/app_icon.ico` (16 to 256 px), used by the program, the
window and the setup. To change the logo, edit the SVG, render it to PNG, and
rebuild the `.ico` from it.

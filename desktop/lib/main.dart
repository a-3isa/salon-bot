import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/settings_repo.dart';
import 'db/app_db.dart';
import 'db/key_store.dart';
import 'security/license.dart';
import 'strings.dart';
import 'ui/app.dart';
import 'ui/setup/license_screen.dart';
import 'ui/theme.dart';

/// Name of the Windows mutex that lets only one app window run.
const _instanceMutexName = r'Local\SalonDesk.SingleInstance';

const _errorAlreadyExists = 183;
const _swRestore = 9;
const _swShow = 5;

/// Handles of the mutexes this process owns. They stay open until the
/// process ends, which is what keeps the next copy out.
final _held = <int>[];

/// Claims the named Windows mutex [name] with one CreateMutexW call.
/// Returns false when another copy of the app (or an earlier call with the
/// same name) already owns it. If Windows cannot create the mutex the app
/// still starts: a salon must never be locked out of its own bookings by
/// this guard. The FFI lookups happen inside this function, so this file
/// can be imported on other systems.
bool claimSingleInstance(String name) {
  final k32 = DynamicLibrary.open('kernel32.dll');
  final createMutex = k32
      .lookupFunction<
        IntPtr Function(Pointer<Void>, Int32, Pointer<Utf16>),
        int Function(Pointer<Void>, int, Pointer<Utf16>)
      >('CreateMutexW');
  final getLastError = k32.lookupFunction<Uint32 Function(), int Function()>(
    'GetLastError',
    isLeaf: true,
  );
  final p = name.toNativeUtf16();
  try {
    final h = createMutex(nullptr, 0, p);
    final err = getLastError(); // read right after the call
    if (h == 0) return true; // cannot tell: fail open
    if (err == _errorAlreadyExists) {
      k32
          .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
            'CloseHandle',
          )
          .call(h);
      return false;
    }
    _held.add(h);
    return true;
  } finally {
    calloc.free(p);
  }
}

/// Of [windows] (window handle, process id), the first one that belongs to
/// another process than [ownPid]; null when there is none. This is what keeps
/// the second copy from bringing its own window forward.
int? otherProcessWindow(List<(int, int)> windows, int ownPid) {
  for (final (hwnd, pid) in windows) {
    // pid 0: the window was destroyed while we looked.
    if (pid != 0 && pid != ownPid) return hwnd;
  }
  return null;
}

/// Brings the window of the copy that is already running to the front: finds
/// every top-level window of the runner class, skips the ones of this
/// process, restores it if minimized and asks Windows to focus it. Windows
/// may refuse to move focus to a background process; then its taskbar button
/// flashes, which is accepted.
void bringFirstWindowForward() {
  final k32 = DynamicLibrary.open('kernel32.dll');
  final u32 = DynamicLibrary.open('user32.dll');
  final ownPid = k32
      .lookupFunction<Uint32 Function(), int Function()>('GetCurrentProcessId')
      .call();
  final findEx = u32
      .lookupFunction<
        IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>),
        int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)
      >('FindWindowExW');
  final threadProcess = u32
      .lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId');
  final isIconic = u32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsIconic');
  final showWindow = u32
      .lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
        'ShowWindow',
      );
  final setForeground = u32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'SetForegroundWindow',
      );
  final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
  // The runner's window title (windows/runner/main.cpp): keeps another
  // Flutter app from being brought forward.
  final title = 'salon_desk'.toNativeUtf16();
  final pidOut = calloc<Uint32>();
  try {
    final windows = <(int, int)>[];
    var hwnd = 0;
    for (var i = 0; i < 50; i++) {
      hwnd = findEx(0, hwnd, cls, title);
      if (hwnd == 0) break;
      threadProcess(hwnd, pidOut);
      windows.add((hwnd, pidOut.value));
    }
    final target = otherProcessWindow(windows, ownPid);
    if (target != null) {
      showWindow(target, isIconic(target) != 0 ? _swRestore : _swShow);
      setForeground(target);
    }
  } finally {
    calloc.free(cls);
    calloc.free(title);
    calloc.free(pidOut);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows && !claimSingleInstance(_instanceMutexName)) {
    bringFirstWindowForward();
    exit(0);
  }
  // The license is checked BEFORE the database is opened: the tenant id the
  // database belongs to comes from the license. Without a good license for
  // this PC only the license screen runs.
  final String pc;
  final Directory folder;
  try {
    pc = machineId();
    folder = _appFolder();
  } catch (e) {
    runApp(_StartFailed(error: e));
    return;
  }
  runApp(
    LicenseGate(
      licenseFile: File(
        '${folder.path}${Platform.pathSeparator}$licenseFileName',
      ),
      machineId: pc,
      openApp: (license) => _openApp(folder, license, pc),
      failed: (e) => _StartFailed(error: e),
    ),
  );
}

/// The folder of the app's files (database, key, license).
Directory _appFolder() {
  final base = Platform.environment['LOCALAPPDATA'] ?? Directory.current.path;
  final folder = Directory('$base${Platform.pathSeparator}SalonDesk');
  folder.createSync(recursive: true);
  return folder;
}

/// Opens the salon's database for the licensed [license] and builds the app.
/// The edition the app reports is the license's: it is written over the saved
/// setting at every start.
Future<Widget> _openApp(Directory folder, License license, String pc) async {
  final key = await DpapiKeyStore(folder).readOrCreate('db');
  final db = await AppDb.open(
    File('${folder.path}${Platform.pathSeparator}salon.db'),
    key,
    tenantId: license.tenantId,
  );
  await pinEdition(db, license.edition);
  return ProviderScope(
    overrides: [
      dbProvider.overrideWithValue(db),
      licenseProvider.overrideWithValue(license),
      machineIdProvider.overrideWithValue(pc),
    ],
    child: const SalonApp(),
  );
}

/// Shown when the database cannot be opened. It never touches the data.
class _StartFailed extends StatelessWidget {
  const _StartFailed({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    final t = SignTheme.of('signboard');
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: t.toThemeData(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                S.startFailed,
                style: TextStyle(
                  fontFamily: SignTheme.display,
                  fontSize: 48,
                  color: t.ink,
                ),
              ),
              Text(S.startFailedHint),
              Text(
                '$error',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: t.ink, fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

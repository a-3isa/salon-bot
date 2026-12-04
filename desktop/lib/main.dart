import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'db/app_db.dart';
import 'db/key_store.dart';
import 'strings.dart';
import 'ui/app.dart';
import 'ui/theme.dart';

/// Name of the Windows mutex that lets only one app window run.
const _instanceMutexName = r'Local\SalonDesk.SingleInstance';

// Same approach as lib/db/key_store.dart: kernel32 through dart:ffi.
final _k32 = DynamicLibrary.open('kernel32.dll');
final int Function(int, int, Pointer<Utf16>) _openMutex = _k32
    .lookupFunction<
      IntPtr Function(Uint32, Int32, Pointer<Utf16>),
      int Function(int, int, Pointer<Utf16>)
    >('OpenMutexW');
final int Function(Pointer<Void>, int, Pointer<Utf16>) _createMutex = _k32
    .lookupFunction<
      IntPtr Function(Pointer<Void>, Int32, Pointer<Utf16>),
      int Function(Pointer<Void>, int, Pointer<Utf16>)
    >('CreateMutexW');
final int Function(int) _closeHandle = _k32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

final _u32 = DynamicLibrary.open('user32.dll');
final int Function(Pointer<Utf16>, Pointer<Utf16>) _findWindow = _u32
    .lookupFunction<
      IntPtr Function(Pointer<Utf16>, Pointer<Utf16>),
      int Function(Pointer<Utf16>, Pointer<Utf16>)
    >('FindWindowW');
final int Function(int, int) _showWindow = _u32
    .lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
      'ShowWindow',
    );
final int Function(int) _setForeground = _u32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'SetForegroundWindow',
    );

const _synchronize = 0x00100000;
const _swRestore = 9;

/// Handles of the mutexes this process owns. They stay open until the
/// process ends, which is what keeps the next copy out.
final _held = <int>[];

/// Claims the named Windows mutex [name]. Returns false when another copy of
/// the app (or an earlier call with the same name) already owns it. If
/// Windows cannot create the mutex the app still starts: a salon must never
/// be locked out of its own bookings by this guard.
bool claimSingleInstance(String name) {
  final p = name.toNativeUtf16();
  try {
    final existing = _openMutex(_synchronize, 0, p);
    if (existing != 0) {
      _closeHandle(existing);
      return false;
    }
    final h = _createMutex(nullptr, 0, p);
    if (h != 0) _held.add(h);
    return true;
  } finally {
    calloc.free(p);
  }
}

/// Brings the window of the copy that is already running to the front. When
/// Windows refuses to move focus, its taskbar button just flashes.
void bringFirstWindowForward() {
  final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
  try {
    final hwnd = _findWindow(cls, nullptr);
    if (hwnd != 0) {
      _showWindow(hwnd, _swRestore);
      _setForeground(hwnd);
    }
  } finally {
    calloc.free(cls);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows && !claimSingleInstance(_instanceMutexName)) {
    bringFirstWindowForward();
    exit(0);
  }
  try {
    final db = await _openDatabase();
    runApp(
      ProviderScope(
        overrides: [dbProvider.overrideWithValue(db)],
        child: const SalonApp(),
      ),
    );
  } catch (e) {
    runApp(_StartFailed(error: e));
  }
}

Future<AppDb> _openDatabase() async {
  final base = Platform.environment['LOCALAPPDATA'] ?? Directory.current.path;
  final folder = Directory('$base${Platform.pathSeparator}SalonDesk');
  folder.createSync(recursive: true);
  final key = await DpapiKeyStore(folder).readOrCreate('db');
  return AppDb.open(
    File('${folder.path}${Platform.pathSeparator}salon.db'),
    key,
    tenantId: _tenantId(folder),
  );
}

/// STUB until Task 16 (license): the salon's tenant id comes from the
/// license then. Until it exists, one random id is made on the first run and
/// kept in `tenant.id` beside the database.
String _tenantId(Directory folder) {
  final f = File('${folder.path}${Platform.pathSeparator}tenant.id');
  if (f.existsSync()) {
    final id = f.readAsStringSync().trim();
    if (id.isNotEmpty) return id;
  }
  final id = const Uuid().v4();
  f.writeAsStringSync(id, flush: true);
  return id;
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

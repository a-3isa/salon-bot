import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:win32/win32.dart';

/// Size of a database key in bytes.
const int dbKeyLength = 32;

// CRYPTPROTECT_UI_FORBIDDEN: never show a window.
const int _uiForbidden = 0x1;

final _k32 = DynamicLibrary.open('kernel32.dll');
final int Function(Pointer<Void>, int, Pointer<Utf16>) _createMutex = _k32
    .lookupFunction<
      IntPtr Function(Pointer<Void>, Int32, Pointer<Utf16>),
      int Function(Pointer<Void>, int, Pointer<Utf16>)
    >('CreateMutexW');
final int Function(int, int) _waitFor = _k32
    .lookupFunction<Uint32 Function(IntPtr, Uint32), int Function(int, int)>(
      'WaitForSingleObject',
    );
final int Function(int) _releaseMutex = _k32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('ReleaseMutex');
final int Function(int) _closeHandle = _k32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

/// A key file exists but cannot be unlocked or has the wrong size. It is
/// never overwritten: the database it protects would be lost for good.
class KeyUnreadable implements Exception {
  KeyUnreadable(this.name, this.reason);
  final String name;
  final String reason;
  @override
  String toString() => 'KeyUnreadable($name): $reason';
}

/// No key exists and the caller said it must not create one.
class KeyMissing implements Exception {
  KeyMissing(this.name);
  final String name;
  @override
  String toString() => 'KeyMissing($name)';
}

abstract class KeyStore {
  /// Returns the key called [name]. With [mayCreate] false and no key saved,
  /// throws [KeyMissing]. A key that exists but is damaged throws
  /// [KeyUnreadable] and is left as it is.
  Future<Uint8List> readOrCreate(String name, {bool mayCreate = true});

  /// Saves [key] (exactly 32 bytes) under [name], replacing any older one.
  Future<void> write(String name, Uint8List key);
}

Uint8List _newKey() {
  final r = Random.secure();
  return Uint8List.fromList(List.generate(dbKeyLength, (_) => r.nextInt(256)));
}

void _checkKey(Uint8List key) {
  if (key.length != dbKeyLength) {
    throw ArgumentError.value(key.length, 'key.length', 'must be $dbKeyLength');
  }
}

void _checkName(String name) {
  if (name.isEmpty ||
      !RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(name) ||
      name.startsWith('.')) {
    throw ArgumentError.value(name, 'name', 'must be a plain file name');
  }
}

/// Keeps keys in memory. Tests only.
class MemoryKeyStore implements KeyStore {
  final Map<String, Uint8List> _keys = {};

  @override
  Future<Uint8List> readOrCreate(String name, {bool mayCreate = true}) async {
    final have = _keys[name];
    if (have != null) return Uint8List.fromList(have);
    if (!mayCreate) throw KeyMissing(name);
    final k = _newKey();
    _keys[name] = k;
    return Uint8List.fromList(k);
  }

  @override
  Future<void> write(String name, Uint8List key) async {
    _checkKey(key);
    _keys[name] = Uint8List.fromList(key);
  }
}

/// Keeps keys in files of [folder], locked with Windows DPAPI (the key can be
/// opened only by the same Windows user on the same PC).
class DpapiKeyStore implements KeyStore {
  /// [afterMissingCheck] is for tests: it runs after "no key file" was seen
  /// and before this store creates one, so a test can play a second app
  /// window that creates the key at that moment.
  DpapiKeyStore(this.folder, {this.afterMissingCheck});

  final Directory folder;
  @visibleForTesting
  final void Function()? afterMissingCheck;

  File _file(String name) {
    _checkName(name);
    return File('${folder.path}${Platform.pathSeparator}$name.key');
  }

  @override
  Future<Uint8List> readOrCreate(String name, {bool mayCreate = true}) async {
    final f = _file(name);
    // A few rounds: another app window may create the key between our
    // look and our create. The create step never replaces a file.
    for (var round = 0; round < 5; round++) {
      final sealed = _readIfThere(f, name);
      if (sealed != null) return _open(name, sealed);
      if (!mayCreate) throw KeyMissing(name);
      afterMissingCheck?.call();
      final key = _newKey();
      if (_withLock(f, () => _publishNew(f, protect(key)))) return key;
    }
    throw KeyUnreadable(name, 'could not create or read the key file');
  }

  /// The file bytes, or null when there is no such file. Any other failure
  /// (no access, folder unreadable) is reported, never taken for "missing".
  Uint8List? _readIfThere(File f, String name) {
    try {
      return f.readAsBytesSync();
    } on PathNotFoundException {
      return null;
    } on FileSystemException catch (e) {
      throw KeyUnreadable(name, 'cannot read the file: ${e.message}');
    }
  }

  Uint8List _open(String name, Uint8List sealed) {
    final Uint8List key;
    try {
      key = unprotect(sealed);
    } on KeyUnreadable catch (e) {
      throw KeyUnreadable(name, e.reason);
    }
    if (key.length != dbKeyLength) {
      throw KeyUnreadable(name, 'key has ${key.length} bytes');
    }
    return key;
  }

  /// Replaces the key. Everything from reading the old key to putting the
  /// new one in place runs under a lock shared by all app windows, so:
  /// every key that was ever live is either still live or in a `.bak` copy.
  ///
  /// Crash points (the key file is never missing, so [readOrCreate] never
  /// makes a new key by mistake):
  /// - before the lock: only a stray `.tmp` file;
  /// - holding the lock: Windows frees it when the process dies;
  /// - after the copy, before the move: the old key is live, plus a copy;
  /// - the move itself is one atomic rename: old key or new key is live;
  /// - after the move: the new key is live, the old one is in the copy.
  @override
  Future<void> write(String name, Uint8List key) async {
    _checkKey(key);
    final f = _file(name);
    folder.createSync(recursive: true);
    final tmp = _writeTemp(f, protect(key));
    try {
      _withLock(f, () {
        // Keep what is there (even if unreadable) before replacing it.
        final old = _readIfThere(f, name);
        if (old != null) _saveCopy(f, old);
        _move(tmp, f, replace: true);
      });
    } catch (_) {
      _deleteQuietly(tmp);
      rethrow;
    }
  }

  void _deleteQuietly(File f) {
    try {
      if (f.existsSync()) f.deleteSync();
    } on FileSystemException {
      // The first error is the one worth reporting.
    }
  }

  /// Writes [bytes] to a new `.bak` file that did not exist before.
  void _saveCopy(File f, Uint8List bytes) {
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
      RegExp(r'[^0-9TZ]'),
      '',
    );
    for (var i = 0; ; i++) {
      final copy = File('${f.path}.bak-$stamp${i == 0 ? '' : '-$i'}');
      try {
        copy.createSync(exclusive: true); // never replaces a copy
      } on PathExistsException {
        continue;
      }
      final raf = copy.openSync(mode: FileMode.writeOnly);
      try {
        raf.writeFromSync(bytes);
        raf.flushSync();
      } finally {
        raf.closeSync();
      }
      return;
    }
  }

  /// Runs [body] while holding a Windows mutex named after the key file, so
  /// two app windows (or isolates) never write the same key at once. The
  /// whole body is synchronous, so it stays on one thread, as a mutex needs.
  T _withLock<T>(File f, T Function() body) {
    final id = _fnv(f.absolute.path.toLowerCase());
    final nameBuf = (r'Local\salon_key_' + id).toNativeUtf16();
    final handle = _createMutex(nullptr, 0, nameBuf);
    calloc.free(nameBuf);
    if (handle == 0) {
      throw FileSystemException('cannot create the key lock', f.path);
    }
    try {
      final r = _waitFor(handle, 20000);
      // 0: got it; 128: the last owner died holding it, still ours now.
      if (r != 0 && r != 128) {
        throw FileSystemException(
          'the key file is locked by another app',
          f.path,
        );
      }
      try {
        return body();
      } finally {
        _releaseMutex(handle);
      }
    } finally {
      _closeHandle(handle);
    }
  }

  static String _fnv(String text) {
    var h = 0xcbf29ce484222325;
    for (final c in text.codeUnits) {
      h = ((h ^ c) * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return h.toRadixString(16);
  }

  /// Writes the sealed key to a uniquely named temp file next to [f].
  File _writeTemp(File f, Uint8List sealed) {
    folder.createSync(recursive: true);
    final r = Random.secure();
    final tag = List.generate(
      6,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final tmp = File('${f.path}.$tag.tmp');
    final raf = tmp.openSync(mode: FileMode.writeOnly);
    try {
      raf.writeFromSync(sealed);
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    return tmp;
  }

  /// Puts the key in place only when there is no file yet. Returns false
  /// when somebody else was first (nothing is replaced).
  bool _publishNew(File f, Uint8List sealed) {
    final tmp = _writeTemp(f, sealed);
    try {
      return _move(tmp, f, replace: false);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync();
    }
  }

  /// MoveFileEx: atomic, and without [replace] it fails when the target
  /// exists (Dart's rename would silently replace it).
  bool _move(File from, File to, {required bool replace}) {
    // A reader that has the key file open for a moment makes a replace
    // fail with "access denied": try again shortly.
    for (var attempt = 0; ; attempt++) {
      try {
        return _moveOnce(from, to, replace: replace);
      } on FileSystemException {
        if (!replace || attempt >= 100) rethrow;
        sleep(const Duration(milliseconds: 10));
      }
    }
  }

  bool _moveOnce(File from, File to, {required bool replace}) {
    return using((arena) {
      final a = from.path.toNativeUtf16(allocator: arena);
      final b = to.path.toNativeUtf16(allocator: arena);
      final flags = replace
          ? MOVEFILE_WRITE_THROUGH | MOVEFILE_REPLACE_EXISTING
          : MOVEFILE_WRITE_THROUGH;
      final r = MoveFileEx(PCWSTR(a), PCWSTR(b), flags);
      if (r.value) return true;
      if (!replace &&
          (r.error == ERROR_ALREADY_EXISTS || r.error == ERROR_FILE_EXISTS)) {
        return false;
      }
      throw FileSystemException(
        'cannot move the key file (${r.error})',
        to.path,
      );
    });
  }

  /// Locks [data] for the current Windows user.
  static Uint8List protect(Uint8List data) {
    return using((arena) {
      final input = arena<CRYPT_INTEGER_BLOB>();
      final buf = arena<Uint8>(data.isEmpty ? 1 : data.length);
      buf.asTypedList(data.length).setAll(0, data);
      input.ref
        ..cbData = data.length
        ..pbData = buf;
      final output = arena<CRYPT_INTEGER_BLOB>();
      final r = CryptProtectData(input, null, null, null, _uiForbidden, output);
      if (!r.value) {
        throw StateError('CryptProtectData failed (${r.error})');
      }
      try {
        return Uint8List.fromList(
          output.ref.pbData.asTypedList(output.ref.cbData),
        );
      } finally {
        HLOCAL(output.ref.pbData).close();
      }
    });
  }

  /// Opens data locked by [protect]. Throws [KeyUnreadable] when it cannot be.
  static Uint8List unprotect(Uint8List sealed) {
    if (sealed.isEmpty) throw KeyUnreadable('', 'the file is empty');
    return using((arena) {
      final input = arena<CRYPT_INTEGER_BLOB>();
      final buf = arena<Uint8>(sealed.length);
      buf.asTypedList(sealed.length).setAll(0, sealed);
      input.ref
        ..cbData = sealed.length
        ..pbData = buf;
      final output = arena<CRYPT_INTEGER_BLOB>();
      final r = CryptUnprotectData(
        input,
        null,
        null,
        null,
        _uiForbidden,
        output,
      );
      if (!r.value) {
        throw KeyUnreadable('', 'Windows could not unlock it (${r.error})');
      }
      try {
        return Uint8List.fromList(
          output.ref.pbData.asTypedList(output.ref.cbData),
        );
      } finally {
        HLOCAL(output.ref.pbData).close();
      }
    });
  }
}

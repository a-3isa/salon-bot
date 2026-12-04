import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/core/app_paths.dart';

/// A made-up user. No real profile is read or written by these tests.
const _env = {
  'USERPROFILE': r'C:\Users\sam',
  'LOCALAPPDATA': r'C:\Users\sam\AppData\Local',
  'APPDATA': r'C:\Users\sam\AppData\Roaming',
};

void main() {
  group('the data folder', () {
    test('is SalonDesk in the user profile folder, never under AppData', () {
      final path = appFolderPath(_env);
      expect(path, r'C:\Users\sam\SalonDesk');
      expect(
        isInsideAny(path, [_env['LOCALAPPDATA']!, _env['APPDATA']!]),
        isFalse,
      );
    });

    test('does not use LOCALAPPDATA or APPDATA at all', () {
      expect(
        appFolderPath({
          'USERPROFILE': r'D:\Profiles\ali',
          'LOCALAPPDATA': r'Z:\somewhere\else',
          'APPDATA': r'Z:\other',
        }),
        r'D:\Profiles\ali\SalonDesk',
      );
    });

    test('an unknown profile folder is an error, not the current folder', () {
      expect(() => appFolderPath({}), throwsStateError);
      expect(() => appFolderPath({'USERPROFILE': '  '}), throwsStateError);
      expect(() => appFolderPath({'LOCALAPPDATA': r'C:\x'}), throwsStateError);
    });

    test('the database and the license are files of that folder', () {
      final home = Directory.systemTemp.createTempSync('salon_paths');
      addTearDown(() => home.deleteSync(recursive: true));
      final folder = appFolder({'USERPROFILE': home.path});
      expect(folder.existsSync(), isTrue);
      final files = AppFiles(folder);
      expect(
        files.database.path,
        '${folder.path}${Platform.pathSeparator}salon.db',
      );
      expect(
        files.license.path,
        '${folder.path}${Platform.pathSeparator}license.json',
      );
      expect(folder.path, '${home.path}${Platform.pathSeparator}SalonDesk');
    });

    test('an old folder under LOCALAPPDATA is left alone, and the new folder '
        'starts empty (no database appears)', () {
      final home = Directory.systemTemp.createTempSync('salon_paths');
      addTearDown(() => home.deleteSync(recursive: true));
      final sep = Platform.pathSeparator;
      final old = Directory(
        '${home.path}${sep}AppData${sep}Local${sep}SalonDesk',
      )..createSync(recursive: true);
      final oldDb = File('${old.path}${sep}salon.db')
        ..writeAsBytesSync([1, 2, 3, 4]);
      final oldLicense = File('${old.path}${sep}license.json')
        ..writeAsStringSync('old');

      final folder = appFolder({
        'USERPROFILE': home.path,
        'LOCALAPPDATA': '${home.path}${sep}AppData${sep}Local',
      });

      expect(folder.listSync(), isEmpty);
      expect(AppFiles(folder).database.existsSync(), isFalse);
      expect(AppFiles(folder).license.existsSync(), isFalse);
      expect(oldDb.readAsBytesSync(), [1, 2, 3, 4]);
      expect(oldLicense.readAsStringSync(), 'old');
      expect(old.listSync().length, 2);
    });

    test('only app_paths.dart reads LOCALAPPDATA, APPDATA or USERPROFILE', () {
      final users = <String>[];
      for (final f in Directory('lib').listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        if (f.path.endsWith('.g.dart')) continue;
        final text = f.readAsStringSync();
        if (RegExp('LOCALAPPDATA|APPDATA|USERPROFILE').hasMatch(text)) {
          users.add(f.path.replaceAll(r'\', '/'));
        }
      }
      expect(users, ['lib/core/app_paths.dart']);
    });
  });

  group('folders a backup may not be in', () {
    final roots = backupForbiddenRoots(_env);

    test('are the two AppData folders and the data folder', () {
      expect(roots, [
        r'C:\Users\sam\AppData\Local',
        r'C:\Users\sam\AppData\Roaming',
        r'C:\Users\sam\SalonDesk',
      ]);
    });

    test('a variable that is not set adds no root', () {
      expect(backupForbiddenRoots({}), isEmpty);
      expect(
        backupForbiddenRoots({'APPDATA': r'C:\a\Roaming', 'LOCALAPPDATA': ''}),
        [r'C:\a\Roaming'],
      );
    });

    for (final root in [
      r'C:\Users\sam\AppData\Local',
      r'C:\Users\sam\AppData\Roaming',
      r'C:\Users\sam\SalonDesk',
    ]) {
      test('$root, its subfolders, any case, any slash are refused', () {
        expect(isInsideAny(root, roots), isTrue);
        expect(isInsideAny('$root\\Backups', roots), isTrue);
        expect(isInsideAny('$root\\a\\b\\c', roots), isTrue);
        expect(isInsideAny('$root\\', roots), isTrue);
        expect(isInsideAny(root.toUpperCase(), roots), isTrue);
        expect(isInsideAny(root.toLowerCase(), roots), isTrue);
        expect(isInsideAny(root.replaceAll(r'\', '/'), roots), isTrue);
        expect(isInsideAny('$root\\x\\..\\y', roots), isTrue);
        expect(isInsideAny('  $root  ', roots), isTrue);
      });
    }

    test('other folders are allowed, also look-alike names', () {
      for (final ok in [
        r'D:\Backups',
        r'E:\',
        r'C:\Users\sam\Documents\Backups',
        r'C:\Users\sam',
        r'C:\Users\sam\AppData',
        r'C:\Users\sam\AppData\LocalLow',
        r'C:\Users\sam\SalonDesk2',
        r'C:\Users\sam\SalonDeskBackups',
        r'C:\Users\sam\AppData\Local2',
        r'C:\Users\sam\SalonDesk\..\Backups',
      ]) {
        expect(isInsideAny(ok, roots), isFalse, reason: ok);
      }
    });
  });
}

import 'dart:io';

import 'package:path/path.dart' as p;

import '../security/license.dart' show licenseFileName;

/// Name of the app's data folder, inside the user's profile folder.
const appFolderName = 'SalonDesk';

/// Name of the database file in the data folder.
const databaseFileName = 'salon.db';

/// The path of the app's data folder: `<user profile>\SalonDesk`.
///
/// It is NOT under AppData on purpose. A program installed from an MSIX
/// package has its new files under `AppData\Local` and `AppData\Roaming`
/// redirected into the package's own space, and Windows deletes that space
/// when the program is uninstalled, reset or repaired. The profile folder
/// itself is not redirected. It is also not Documents (OneDrive may sync an
/// open database there) and not ProgramData (rights differ per user).
///
/// [env] is the process environment. Tests give their own, so no real
/// profile is touched. Throws [StateError] when the profile folder is not
/// known: the app must not guess a folder for money data.
String appFolderPath(Map<String, String> env) {
  final home = (env['USERPROFILE'] ?? '').trim();
  if (home.isEmpty) throw StateError('USERPROFILE is not set');
  return p.windows.join(home, appFolderName);
}

/// The data folder, created when missing. This is the ONE place the folder
/// comes from: the database, the key file and the license file all live in
/// it (see [AppFiles]). Never reads, moves or deletes the old folder under
/// `%LOCALAPPDATA%` that development builds used.
Directory appFolder([Map<String, String>? env]) {
  final dir = Directory(appFolderPath(env ?? Platform.environment));
  dir.createSync(recursive: true);
  return dir;
}

/// The files of the app inside its data [folder]. The key file is made by
/// the key store, which is given [folder] itself.
class AppFiles {
  const AppFiles(this.folder);

  final Directory folder;

  File get database => File(p.join(folder.path, databaseFileName));
  File get license => File(p.join(folder.path, licenseFileName));
}

/// Folders a backup must not be put in: the two AppData folders (packaged
/// programs lose them) and the data folder itself (a backup beside the data
/// it protects is no backup). Empty variables are skipped.
List<String> backupForbiddenRoots(Map<String, String> env) {
  String? known(String key) {
    final v = (env[key] ?? '').trim();
    return v.isEmpty ? null : v;
  }

  return [
    ?known('LOCALAPPDATA'),
    ?known('APPDATA'),
    if (known('USERPROFILE') != null) appFolderPath(env),
  ];
}

/// True when [path] is one of [roots] or inside one. Case and slash style do
/// not matter (Windows paths).
bool isInsideAny(String path, List<String> roots) {
  final target = p.windows.normalize(path.trim());
  for (final root in roots) {
    final r = p.windows.normalize(root);
    if (p.windows.equals(r, target) || p.windows.isWithin(r, target)) {
      return true;
    }
  }
  return false;
}

/// Why a folder cannot hold the backups.
enum FolderProblem {
  /// Inside one of [backupForbiddenRoots].
  insideApp,

  /// The folder does not exist (a stick that came back under another letter).
  missing,
}

/// The ONE check of a backup folder, for first-run setup and for the settings
/// page: not inside a forbidden root, and there. Null when it is fine.
Future<FolderProblem?> checkBackupFolder(
  String path,
  List<String> forbidden,
) async {
  if (isInsideAny(path, forbidden)) return FolderProblem.insideApp;
  if (!await Directory(path).exists()) return FolderProblem.missing;
  return null;
}

/// The words for a [FolderProblem] are in `S` (`suFolderInsideApp`,
/// `suBadFolder`).

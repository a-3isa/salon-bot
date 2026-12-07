import 'package:file_selector/file_selector.dart';

/// Asks Windows for a backup file (`.sbk`) and returns its path, or null when
/// the person cancels.
Future<String?> pickBackupFile() async {
  const backups = XTypeGroup(label: 'backups', extensions: ['sbk']);
  final file = await openFile(acceptedTypeGroups: [backups]);
  return file?.path;
}

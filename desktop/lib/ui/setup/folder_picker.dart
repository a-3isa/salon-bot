import 'package:file_selector/file_selector.dart';

/// Asks Windows for a folder and returns its path, or null when the person
/// cancels.
Future<String?> pickFolder() => getDirectoryPath();

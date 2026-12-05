import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

/// Biggest logo file the settings accept (it is saved inside the database
/// and drawn on every receipt).
const maxLogoBytes = 300 * 1024;

/// Asks Windows for a picture file and returns its bytes, or null when the
/// person cancels. A file bigger than [maxLogoBytes] is still returned: the
/// settings screen tells the person it is too big.
Future<Uint8List?> pickLogoFile() async {
  const images = XTypeGroup(
    label: 'images',
    extensions: ['png', 'jpg', 'jpeg'],
  );
  final file = await openFile(acceptedTypeGroups: [images]);
  if (file == null) return null;
  return file.readAsBytes();
}

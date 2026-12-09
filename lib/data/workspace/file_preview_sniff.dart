import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// File-preview classification shared by the workspace browser and the file
/// page. This is intentionally tiny: the retired legacy host-file tool set no
/// longer lives here, but the preview still needs the two predicates it owned.
const imageExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'};

/// How much of a file is checked for a null byte before calling it text.
const binaryProbeBytes = 8 * 1024;

bool looksLikeImage(String path) =>
    imageExtensions.contains(p.extension(path).toLowerCase());

/// Whether a file is small and NUL free enough to be treated as text. The
/// caller decides what to do with the answer; this only does the sniff.
Future<bool> sniffsAsText(File file) async {
  if (!await file.exists()) return false;
  final length = await file.length();
  if (length == 0) return true;
  final raf = await file.open();
  try {
    final probeLength = length < binaryProbeBytes ? length : binaryProbeBytes;
    final buffer = await raf.read(probeLength);
    if (buffer.contains(0)) return false;
    utf8.decode(buffer, allowMalformed: false);
    return true;
  } on FormatException {
    return false;
  } finally {
    await raf.close();
  }
}

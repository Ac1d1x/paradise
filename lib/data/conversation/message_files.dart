import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<File> chatDocumentFile(String directory, String name) async {
  final base = await getApplicationDocumentsDirectory();
  final folder = Directory('${base.path}/$directory');
  if (!folder.existsSync()) folder.createSync(recursive: true);
  final safeName = name.replaceAll(RegExp(r'[^\w.\-]'), '_');
  return File(
      '${folder.path}/${DateTime.now().millisecondsSinceEpoch}_$safeName');
}

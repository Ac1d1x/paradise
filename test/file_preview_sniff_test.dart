import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/workspace/file_preview_sniff.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('file_preview_sniff');
  });

  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  test('image extensions are recognised case-insensitively', () {
    expect(looksLikeImage('/workspace/a.PNG'), isTrue);
    expect(looksLikeImage('/workspace/a.webp'), isTrue);
    expect(looksLikeImage('/workspace/a.txt'), isFalse);
  });

  test('utf8 text sniffs as text', () async {
    final f = await File('${tmp.path}/a.txt').writeAsString('hello 世界');
    expect(await sniffsAsText(f), isTrue);
  });

  test('a null byte marks the file as binary', () async {
    final f = await File('${tmp.path}/a.bin').writeAsBytes([65, 0, 66]);
    expect(await sniffsAsText(f), isFalse);
  });

  test('invalid utf8 is not text', () async {
    final f = await File('${tmp.path}/a.bad').writeAsBytes([0xff, 0xfe, 0xfd]);
    expect(await sniffsAsText(f), isFalse);
  });

  test('missing files fail closed', () async {
    expect(await sniffsAsText(File('${tmp.path}/missing')), isFalse);
  });
}

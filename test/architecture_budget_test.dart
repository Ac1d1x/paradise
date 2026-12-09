import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Keeps the split from silently collapsing back into god files.
void main() {
  final root = Directory.current;

  int linesOf(String path) {
    final file = File(p.join(root.path, path));
    expect(file.existsSync(), isTrue, reason: '$path must exist');
    return file.readAsLinesSync().length;
  }

  test('public facades and domain files stay inside their line budgets', () {
    expect(linesOf('lib/data/store.dart'), lessThanOrEqualTo(700));
    expect(linesOf('lib/data/human/companion_conversation.dart'),
        lessThanOrEqualTo(500));
    expect(linesOf('lib/data/human/companion_engine.dart'),
        lessThanOrEqualTo(1200));
    final toolDir =
        Directory(p.join(root.path, 'lib/data/human/tools'));
    expect(toolDir.existsSync(), isTrue);
    for (final file in toolDir.listSync().whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      expect(file.readAsLinesSync().length, lessThanOrEqualTo(250),
          reason: '${p.basename(file.path)} must stay a focused tool domain');
    }
  });

  test('backup and retired workspace implementations stay in their homes', () {
    final dataRoot = Directory(p.join(root.path, 'lib/data'));
    for (final file in dataRoot.listSync().whereType<File>()) {
      final name = p.basename(file.path);
      expect(name.startsWith('backup_'), isFalse,
          reason: '$name belongs under lib/data/backup/');
      expect(name, isNot('auto_backup.dart'));
      expect(name, isNot('full_backup.dart'));
    }
    expect(
        File(p.join(
                root.path, 'lib/data/workspace/host_file_tools.dart'))
            .existsSync(),
        isFalse);
    expect(
        File(p.join(root.path, 'lib/data/infrastructure/backup_service.dart'))
            .existsSync(),
        isFalse);
  });
}

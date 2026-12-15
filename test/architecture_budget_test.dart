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
    expect(linesOf('lib/data/human/human_mode.dart'), lessThanOrEqualTo(350));
    expect(linesOf('lib/data/tool_center.dart'), lessThanOrEqualTo(200));
    expect(
        File(p.join(root.path, 'lib/data/human/companion_conversation.dart'))
            .existsSync(),
        isFalse,
        reason: 'retired pass-through wrapper must stay deleted');
    expect(
        File(p.join(root.path, 'lib/data/human/companion_engine.dart'))
            .existsSync(),
        isFalse,
        reason: 'retired second reply pipeline must stay deleted');
    for (final name in const [
      'tool_loop.dart',
      'loop_events.dart',
      'loop_compaction.dart',
      'tool_concurrency.dart',
      'chat_persistence.dart',
      'conversation_context.dart',
      'reply_runner.dart',
    ]) {
      expect(linesOf('lib/data/conversation/$name'), lessThanOrEqualTo(350),
          reason: '$name must stay a focused conversation module');
    }
    expect(linesOf('lib/data/conversation/chat_controller.dart'),
        lessThanOrEqualTo(420),
        reason: 'chat_controller.dart must stay a slim facade');
    final engineDir = Directory(p.join(root.path, 'lib/data/human/engine'));
    expect(engineDir.existsSync(), isTrue);
    for (final file in engineDir.listSync().whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      expect(file.readAsLinesSync().length, lessThanOrEqualTo(400),
          reason: '${p.basename(file.path)} must stay a focused engine file');
    }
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
    expect(
        File(p.join(root.path, 'lib/data/backup/full_backup.dart'))
            .existsSync(),
        isFalse,
        reason: 'retired duplicate full-directory backup snapshot must stay deleted');
  });

  test('the seven retired conversational tools never return to the human table',
      () {
    const retired = [
      'send_image',
      'send_video',
      'adjust_rating',
      'list_scheduled',
      'pin_message',
      'edit_message',
      'send_typo',
    ];
    final toolDir = Directory(p.join(root.path, 'lib/data/human/tools'));
    for (final file in toolDir.listSync().whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final name in retired) {
        expect(source.contains(name), isFalse,
            reason:
                '${p.basename(file.path)} still exposes the retired $name');
      }
    }
  });

  test('shared card and MCP tooling stays in the conversation layer', () {
    for (final name in const [
      'card_tool.dart',
      'mcp_tool.dart',
      'schema_compactor.dart',
    ]) {
      expect(
          File(p.join(root.path, 'lib/data/conversation', name)).existsSync(),
          isTrue,
          reason: '$name belongs to the shared conversation layer');
      expect(
          File(p.join(root.path, 'lib/data/human', name)).existsSync(), isFalse,
          reason: '$name must not be duplicated in the companion domain');
    }
  });
}

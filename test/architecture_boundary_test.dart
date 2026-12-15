import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Machine-enforced version of docs/codex/module-boundaries.md.
///
/// The scan is deliberately source based: a generated type graph would miss a
/// newly added file until a build, while a plain import scan fails on the
/// commit that introduces the edge.
void main() {
  final root = Directory.current;
  final lib = Directory(p.join(root.path, 'lib'));

  String rel(File file) =>
      p.relative(file.path, from: root.path).replaceAll('\\', '/');

  Iterable<File> dartFiles(Directory dir) sync* {
    for (final entry in dir.listSync(recursive: true)) {
      if (entry is File && entry.path.endsWith('.dart')) yield entry;
    }
  }

  List<String> references(File file) {
    final out = <String>[];
    final re = RegExp(r'''^\s*(import|export|part)\s+['"]([^'"]+)['"]''');
    for (final line in file.readAsLinesSync()) {
      final match = re.firstMatch(line);
      if (match == null) continue;
      final uri = match.group(2)!;
      if (uri.startsWith('dart:')) continue;
      if (uri.startsWith('package:paradise/')) {
        out.add('lib/${uri.substring('package:paradise/'.length)}');
        continue;
      }
      if (uri.contains(':')) continue;
      out.add(p
          .normalize(p.join(p.dirname(rel(file)), uri))
          .replaceAll('\\', '/'));
    }
    return out;
  }

  void expectNoEdges(String sourceDir, Set<String> forbidden) {
    final dir = Directory(p.join(root.path, sourceDir));
    expect(dir.existsSync(), isTrue, reason: '$sourceDir must exist');
    for (final file in dartFiles(dir)) {
      for (final target in references(file)) {
        for (final blocked in forbidden) {
          final hit = target == blocked || target.startsWith('$blocked/');
          expect(hit, isFalse,
              reason: '${rel(file)} imports $target, crossing the '
                  '$sourceDir -> $blocked boundary');
        }
      }
    }
  }

  test('AI runtime does not reach UI, Store, workspace, features or backups', () {
    expectNoEdges('lib/data/ai', {
      'lib/ui',
      'lib/data/store.dart',
      'lib/data/workspace',
      'lib/data/human',
      'lib/data/agent',
      'lib/data/backup',
    });
  });

  test('workspace runtime does not reach UI, Store, features or backups', () {
    expectNoEdges('lib/data/workspace', {
      'lib/ui',
      'lib/data/store.dart',
      'lib/data/human',
      'lib/data/agent',
      'lib/data/backup',
    });
  });

  test('conversation runtime does not reach UI, Store, human or agent', () {
    expectNoEdges('lib/data/conversation', {
      'lib/ui',
      'lib/data/store.dart',
      'lib/data/human',
      'lib/data/agent',
    });
  });

  test('the human feature domain stays isolated from the retired agent layer',
      () {
    expectNoEdges('lib/data/human', {'lib/data/agent'});
  });

  test('the human engine never imports its tool surface', () {
    expectNoEdges('lib/data/human/engine', {'lib/data/human/tools'});
  });

  test('the capability assembler has zero back edges', () {
    final file =
        File(p.join(root.path, 'lib/data/conversation/capability_assembler.dart'));
    expect(file.existsSync(), isTrue,
        reason: 'capability_assembler.dart belongs to the conversation layer');
    for (final edge in references(file)) {
      expect(edge.startsWith('lib/ui'), isFalse);
      expect(edge.startsWith('lib/data/store.dart'), isFalse);
      expect(edge.startsWith('lib/data/human'), isFalse);
      expect(edge.startsWith('lib/data/agent'), isFalse);
      expect(edge.startsWith('lib/data/workspace'), isFalse);
    }
  });

  test('the MCP transport is a leaf with no feature back edges', () {
    expectNoEdges('lib/data/mcp', {
      'lib/ui',
      'lib/data/store.dart',
      'lib/data/conversation',
      'lib/data/human',
      'lib/data/agent',
      'lib/data/workspace',
      'lib/data/backup',
    });
  });

  test('generation tools stay in the shared layer without back edges', () {
    final file = File(
        p.join(root.path, 'lib/data/conversation/generation_tools.dart'));
    expect(file.existsSync(), isTrue,
        reason: 'generation tools belong to the conversation layer');
    expect(
        File(p.join(root.path, 'lib/data/human/generation_tools.dart'))
            .existsSync(),
        isFalse,
        reason: 'generation tools must not be duplicated in the human domain');
    for (final edge in references(file)) {
      for (final blocked in const [
        'lib/ui',
        'lib/data/store.dart',
        'lib/data/human',
        'lib/data/agent',
        'lib/data/workspace',
        'lib/data/backup',
      ]) {
        expect(edge == blocked || edge.startsWith('$blocked/'), isFalse,
            reason: 'generation_tools.dart imports $edge');
      }
    }
  });

  test('ToolCenter stays decoupled from human and UI domains', () {
    final file = File(p.join(root.path, 'lib/data/tool_center.dart'));
    expect(file.existsSync(), isTrue);
    for (final edge in references(file)) {
      expect(edge.startsWith('lib/data/human'), isFalse,
          reason: 'tool_center.dart must not depend on human');
      expect(edge.startsWith('lib/ui'), isFalse);
      expect(edge.startsWith('lib/data/store.dart'), isFalse);
    }
  });

  test('only ReplyRunner calls runReplyPipeline and only reply_pipeline calls runToolLoop', () {
    final loopCallers = <String>[];
    final loopCall = RegExp(r'\brunToolLoop\s*\(');
    final pipeCallers = <String>[];
    final pipeCall = RegExp(r'\brunReplyPipeline\s*\(');
    for (final file in dartFiles(lib)) {
      final src = file.readAsStringSync();
      if (loopCall.hasMatch(src)) loopCallers.add(rel(file));
      if (pipeCall.hasMatch(src)) pipeCallers.add(rel(file));
    }
    loopCallers.sort();
    pipeCallers.sort();
    expect(loopCallers, const [
      'lib/data/conversation/reply_pipeline.dart',
      'lib/data/conversation/tool_loop.dart',
    ]);
    expect(pipeCallers, const [
      'lib/data/conversation/reply_pipeline.dart',
      'lib/data/conversation/reply_runner.dart',
    ]);
    final humanDir = Directory(p.join(root.path, 'lib/data/human'));
    for (final file in dartFiles(humanDir)) {
      final src = file.readAsStringSync();
      expect(src.contains(loopCall), isFalse);
      expect(src.contains(pipeCall), isFalse);
    }
  });

  test('only the Store facade may be a part owner', () {
    final partOf = RegExp(r'''^\s*part\s+of\s+['"]([^'"]+)['"]''');
    for (final file in dartFiles(lib)) {
      if (rel(file) == 'lib/data/store.dart') continue;
      for (final line in file.readAsLinesSync()) {
        final match = partOf.firstMatch(line);
        if (match == null) continue;
        final target = p
            .normalize(p.join(p.dirname(rel(file)), match.group(1)!))
            .replaceAll('\\', '/');
        fail('${rel(file)} is part of $target; use explicit composition');
      }
    }
    expect(File(p.join(root.path, 'lib/data/store.dart')).existsSync(), isTrue);
    expect(
      File(p.join(root.path, 'lib/data/store.dart'))
          .readAsStringSync()
          .contains(RegExp(r'''part\s+['"]''')),
      isFalse,
      reason: 'Store itself must compose modules, not own their source files',
    );
  });

  test('the retired legacy host file tool implementation stays retired', () {
    expect(File(p.join(root.path, 'lib/data/workspace/host_file_tools.dart'))
        .existsSync(), isFalse);
    expect(
        File(p.join(root.path, 'lib/data/workspace/workspace_errors.dart'))
            .existsSync(),
        isTrue);
    expect(
        File(p.join(root.path, 'lib/data/workspace/file_preview_sniff.dart'))
            .existsSync(),
        isTrue);
  });

  test('the agent wrapper and empty infrastructure directory stay retired', () {
    expect(Directory(p.join(root.path, 'lib/data/agent')).existsSync(), isFalse);
    expect(
        File(p.join(root.path, 'lib/data/agent/agent_mode.dart')).existsSync(),
        isFalse);
    expect(
        Directory(p.join(root.path, 'lib/data/infrastructure')).existsSync(),
        isFalse);
  });

  test('retired non-workspace tools stay deleted', () {
    for (final path in const [
      'lib/data/conversation/clock_tool.dart',
      'lib/data/conversation/fetch_tool.dart',
      'lib/data/conversation/world_tool.dart',
      'lib/data/world_book/migrate.dart',
      'lib/data/human/tools/companion_memory_tools.dart',
      'lib/data/human/tools/companion_chat_tools.dart',
      'lib/data/human/tools/companion_tool_context.dart',
      'lib/data/human/tools/human_tools_prompt.dart',
    ]) {
      expect(File(p.join(root.path, path)).existsSync(), isFalse,
          reason: '$path is retired');
    }
  });

  test('shared tools stay zero-dependency conversation files', () {
    for (final name in const [
      'card_tool.dart',
      'mcp_tool.dart',
      'skill_tool.dart',
      'schema_compactor.dart',
      'capability_assembler.dart',
      'tool_loop.dart',
      'loop_events.dart',
      'loop_compaction.dart',
      'tool_concurrency.dart',
      'generation_tools.dart',
      'reply_pipeline.dart',
      'reply_sink.dart',
    ]) {
      final file = File(p.join(root.path, 'lib/data/conversation', name));
      expect(file.existsSync(), isTrue, reason: '$name must exist');
      for (final edge in references(file)) {
        expect(edge.startsWith('lib/data/human'), isFalse,
            reason: '$name must not depend on the companion domain');
        expect(edge.startsWith('lib/ui'), isFalse,
            reason: '$name must not depend on the UI');
        expect(edge.startsWith('lib/data/store.dart'), isFalse,
            reason: '$name must not depend on the Store facade');
      }
    }
  });
}

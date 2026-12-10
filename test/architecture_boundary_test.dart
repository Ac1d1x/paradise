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

  test('agent and human feature domains are mutually isolated', () {
    expectNoEdges('lib/data/agent', {'lib/data/human'});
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

  test('shared tools stay zero-dependency conversation files', () {
    for (final name in const [
      'card_tool.dart',
      'mcp_tool.dart',
      'schema_compactor.dart',
      'tikz_guard.dart',
      'capability_assembler.dart',
      'tool_loop.dart',
      'loop_events.dart',
      'loop_compaction.dart',
      'tool_concurrency.dart',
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

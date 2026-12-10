import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/mcp_tool.dart';
import 'package:paradise/data/conversation/tool_permission.dart';

McpToolEntry _entry(
  String key, {
  String server = 'docs',
  String serverId = 's1',
  String description = 'Search documents.',
  Map<String, dynamic>? schema,
}) =>
    McpToolEntry(
      key: key,
      serverId: serverId,
      serverName: server,
      name: key,
      description: description,
      schema: schema ?? const {'type': 'object', 'properties': <String, dynamic>{}},
    );

void main() {
  test('no tools means no progressive tool', () {
    expect(
        progressiveMcpTool(
          servers: () => const [],
          tools: () => const [],
          call: (_, __) async => '',
        ),
        isNull);
  });

  test('list filters, ranks and caps the catalogue', () async {
    final tools = [
      _entry('mcp_docs_search', description: 'Search documents and pages.'),
      _entry('mcp_docs_read', description: 'Read one document.'),
      _entry('mcp_files_write', server: 'files', serverId: 's2', description: 'Write a file.'),
    ];
    final tool = progressiveMcpTool(
      servers: () => const [
        McpServerSummary(id: 's1', name: 'docs'),
        McpServerSummary(id: 's2', name: 'files'),
      ],
      tools: () => tools,
      call: (_, __) async => '',
    )!;

    final all = await tool.run({'action': 'list'});
    expect(all, contains('mcp_docs_search'));
    expect(all, contains('mcp_files_write'));

    final docs = await tool.run({'action': 'list', 'server': 'docs'});
    expect(docs, contains('mcp_docs_search'));
    expect(docs, isNot(contains('mcp_files_write')));

    final write = await tool.run({'action': 'list', 'query': 'write'});
    expect(write, contains('mcp_files_write'));
    expect(write, isNot(contains('mcp_docs_search')));

    final limited = await tool.run({'action': 'list', 'limit': 1});
    expect(limited.split('\n').where((line) => line.startsWith('- ')).length, 1);

    final huge = await tool.run({'action': 'list', 'query': 'search'});
    expect(utf8.encode(huge).length, lessThanOrEqualTo(4096));
  });

  test('inspect returns the compacted schema and call keeps the remote permission gate',
      () async {
    final schema = <String, dynamic>{
      'type': 'object',
      'description': 'root',
      'properties': {
        'query': {'type': 'string', 'description': 'x' * 6000},
      },
    };
    final entry = _entry('mcp_docs_search', schema: schema);
    final calls = <Map<String, dynamic>>[];
    final asks = <String>[];
    ToolPerm? permission = ToolPerm.ask;
    var approved = true;
    final tool = progressiveMcpTool(
      servers: () => const [McpServerSummary(id: 's1', name: 'docs')],
      tools: () => [entry],
      call: (entry, args) async {
        calls.add(args);
        return 'remote result';
      },
      permFor: (name, {required external}) {
        expect(name, 'mcp_docs_search');
        expect(external, isTrue);
        return permission;
      },
      askHandler: (name, args) async {
        asks.add(name);
        return approved;
      },
    )!;

    final inspected = await tool.run({'action': 'inspect', 'tool': entry.key});
    final decoded = jsonDecode(inspected) as Map<String, dynamic>;
    final inspectedSchema = decoded['schema'] as Map<String, dynamic>;
    expect(inspectedSchema, isNot(contains('description')));
    expect(inspectedSchema['type'], 'object');

    expect(await tool.run({'action': 'inspect', 'tool': 'missing'}), contains('Error:'));

    approved = false;
    expect(
        await tool.run({
          'action': 'call',
          'tool': entry.key,
          'arguments': {'query': 'x'}
        }),
        contains('did not approve'));
    expect(calls, isEmpty);

    approved = true;
    permission = ToolPerm.deny;
    expect(
        await tool.run({
          'action': 'call',
          'tool': entry.key,
          'arguments': {'query': 'x'}
        }),
        contains('Permission denied'));
    expect(calls, isEmpty);

    permission = ToolPerm.ask;
    expect(
        await tool.run({
          'action': 'call',
          'tool': entry.key,
          'arguments': {'query': 'x'}
        }),
        'remote result');
    expect(asks, ['mcp_docs_search', 'mcp_docs_search']);
    expect(calls, [
      {'query': 'x'}
    ]);
  });

  test('the static catalogue summary stays inside one kilobyte', () {
    final summary = buildMcpCatalogSummary(
      const [McpServerSummary(id: 's1', name: 'docs')],
      [
        for (var i = 0; i < 120; i++)
          _entry('mcp_docs_tool_$i', description: 'A long description ' * 20),
      ],
    );
    expect(utf8.encode(summary).length, lessThanOrEqualTo(1024));
    expect(summary, startsWith('MCP servers: docs (120)'));
  });
}

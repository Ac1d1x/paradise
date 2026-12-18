import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/mcp_tool.dart';
import 'package:paradise/data/conversation/reply_tool.dart';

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
      schema:
          schema ?? const {'type': 'object', 'properties': <String, dynamic>{}},
    );

void main() {
  test('no enabled server means no progressive tool', () {
    expect(
        progressiveMcpTool(
          servers: () => const [],
          tools: () => const [],
          call: (_, __) async => '',
        ),
        isNull);
  });

  test('an enabled server with no available tools has no outer shell', () {
    final tool = progressiveMcpTool(
      servers: () => const [McpServerSummary(id: 's1', name: 'docs')],
      tools: () => const [],
      call: (_, __) async => '',
    );
    expect(tool, isNull);
  });

  test('list filters, ranks and caps the catalogue', () async {
    final tools = [
      _entry('mcp_docs_search', description: 'Search documents and pages.'),
      _entry('mcp_docs_read', description: 'Read one document.'),
      _entry('mcp_files_write',
          server: 'files', serverId: 's2', description: 'Write a file.'),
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
    expect(
        limited.split('\n').where((line) => line.startsWith('- ')).length, 1);

    final huge = await tool.run({'action': 'list', 'query': 'search'});
    expect(utf8.encode(huge).length, lessThanOrEqualTo(4096));
  });

  test('denied remote tools disappear from list, inspect, calls and empty shell',
      () async {
    final entry = _entry('mcp_docs_secret');
    var permission = ToolPerm.ask;
    HTool? buildTool() => progressiveMcpTool(
          servers: () => const [McpServerSummary(id: 's1', name: 'docs')],
          tools: () => [entry],
          call: (_, __) async => 'called',
          permFor: (_, {required external}) => permission,
        );
    final tool = buildTool()!;
    expect(await tool.run({'action': 'list'}), contains(entry.key));
    permission = ToolPerm.deny;
    expect(await tool.run({'action': 'list'}), contains('No MCP tool'));
    expect(await tool.run({'action': 'inspect', 'tool': entry.key}),
        contains('No MCP tool'));
    expect(await tool.run({'action': 'call', 'tool': entry.key}),
        contains('No MCP tool'));
    expect(buildTool(), isNull);
  });

  test(
      'inspect returns the compacted schema and call keeps the remote permission gate',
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

    expect(await tool.run({'action': 'inspect', 'tool': 'missing'}),
        contains('Error:'));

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
        contains('No MCP tool is available'));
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
}

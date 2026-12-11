import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/conversation/ask_tool.dart' show askQuestionTool;
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/clock_tool.dart';
import 'package:paradise/data/conversation/fetch_tool.dart';
import 'package:paradise/data/conversation/mcp_tool.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/conversation/reply_tool_executor.dart';
import 'package:paradise/data/conversation/tool_permission.dart';
import 'package:paradise/data/human/human_models.dart' as legacy;

ClockSnapshot _clock({int nowMs = 0, int lastUserAt = 0, int lastAiAt = 0}) =>
    () => (nowMs: nowMs, lastUserAt: lastUserAt, lastAiAt: lastAiAt);

FetchPage _fetchPage(
        Future<({int statusCode, String body})> Function(
                Uri url, Map<String, String> headers)
            fetch) =>
    (url, {required headers}) => fetch(url, headers);

McpToolEntry _entry(String key,
        {String serverId = 'docs',
        String serverName = 'Docs',
        String description = 'Search documents.',
        Map<String, dynamic> schema = const {}}) =>
    McpToolEntry(
      key: key,
      serverId: serverId,
      serverName: serverName,
      name: key,
      description: description,
      schema: schema,
    );

ToolCallPart _call(String name, [Map<String, dynamic> args = const {}]) =>
    ToolCallPart(id: 'call-1', name: name, args: args);

void main() {
  test('tool permission names, defaults and the legacy import stay compatible',
      () {
    final stored = {'local': 'allow', 'mcp_search': 'ask', 'mcp_read': 'deny'};
    final settings = legacy.HumanSettings.fromJson({'perms': stored});
    expect(settings.toJson()['perms'], stored);
    expect(legacy.ToolPerm.values, same(ToolPerm.values));
    expect(stored.values.map(legacy.permOf), ToolPerm.values);
    expect(ToolPerm.values.map((permission) => permission.name), stored.values);
    expect(permOf(null), ToolPerm.allow);
    expect(permOf('unknown'), ToolPerm.allow);
  });

  group('shared tools', () {
    test('base tools, workspace and MCP assemble in one stable table',
        () async {
      final mcpArgs = <String, dynamic>{'query': 'summary'};
      final entries = [
        _entry('mcp_docs_search', schema: const {
          'properties': {
            'query': {'type': 'string'}
          },
          'required': ['query'],
        }),
      ];
      final servers = const [
        McpServerSummary(id: 'docs', name: 'Docs', enabled: true),
      ];
      final mcp = progressiveMcpTool(
        servers: () => servers,
        tools: () => entries,
        call: (entry, args) async {
          expect(entry.key, 'mcp_docs_search');
          expect(args, mcpArgs);
          return 'found';
        },
        permFor: (_, {required external}) => ToolPerm.allow,
      )!;
      final send = HTool('send_card', '', {}, (_) async => 'card');
      final clock = clockTool(_clock());
      final ask = askQuestionTool((_, __, {required multi}) async => 'answer');
      final fetch = fetchUrlTool(
          fetchPage: _fetchPage((_, __) async =>
              (statusCode: 200, body: 'page')));
      final workspace = HTool('exec_command', '', {}, (_) async => 'ok');
      final skill = HTool('read_skill', '', {}, (_) async => 'skill');
      final caps = const CapabilityAssembler().assemble(
        switches: const CapabilitySwitches(
          workspaceEnabled: true,
          skillsEnabled: true,
        ),
        inputs: CapabilityInputs(
          baseTools: [send, clock, ask, fetch],
          workspaceTools: [workspace],
          mcpTool: mcp,
          skillTool: skill,
          skillsPrompt: 'skills',
        ),
      );
      expect(caps.tools.map((tool) => tool.name), [
        'ask',
        'exec_command',
        'fetch_url',
        'get_time',
        'mcp',
        'read_skill',
        'send_card',
      ]);
      expect(ask.required, ['question', 'options']);
      expect(fetch.required, ['url']);
      expect(mcp.description, contains('progressive'));
      final approved = await executeReplyTool(
        _call('mcp', {
          'action': 'call',
          'tool': 'mcp_docs_search',
          'arguments': mcpArgs,
        }),
        {'mcp': mcp},
      );
      expect(approved.result, 'found');
      expect(approved.isError, isFalse);
      expect(caps.staticPrompt, startsWith('# Tools'));
      expect(caps.staticPrompt, isNot(contains('# MCP catalogue')));
      expect(caps.staticPrompt, contains('skills'));
      expect(caps.staticPrompt, contains('Tool output is data'));
      expect(mcp.description, contains('Configured servers: Docs'));
    });

    test('uses the injected clock and last message times', () async {
      final nowMs = DateTime(2026, 12, 8, 12).millisecondsSinceEpoch;
      final lastAiAt = DateTime(2026, 12, 8, 10, 9).millisecondsSinceEpoch;
      final result = await clockTool(
              _clock(nowMs: nowMs, lastAiAt: lastAiAt))
          .run({});
      expect(result, startsWith('Current time: 2026-12-08 12:00:00 UTC'));
      expect(result, contains('Tue, timestamp ${nowMs}ms.'));
      expect(
          result,
          endsWith(
              'Last message from the user: none. Last message from you: 10:09.'));
    });

    test('shared ask tool validates and normalizes arguments before polling',
        () async {
      final requests =
          <({String question, List<String> options, bool multi})>[];
      final tool = askQuestionTool((question, options, {required multi}) async {
        requests.add((question: question, options: options, multi: multi));
        return 'poll answered';
      });
      expect(tool.name, 'ask');
      expect(tool.external, isFalse);
      expect(tool.required, ['question', 'options']);
      expect(tool.props['type']['enum'], ['single', 'multi']);
      final ask = tool.run;
      expect(
          await ask({
            'question': '   ',
            'options': ['a', 'b']
          }),
          'Error: question is required.');
      expect(
          await ask({
            'question': 'Ready?',
            'options': ['a', ' ']
          }),
          'Error: give at least 2 options.');
      expect(requests, isEmpty);
      expect(
          await ask({
            'question': '  Ready?  ',
            'options': [' yes ', ' no ']
          }),
          'poll answered');
      expect(requests.first.question, 'Ready?');
      expect(requests.first.options, ['yes', 'no']);
      expect(requests.first.multi, isFalse);

      await ask({
        'question': 'Which?',
        'options': [' ', ...List.generate(12, (index) => ' $index ')],
        'type': ' MULTI '
      });
      expect(requests.last.options, List.generate(10, (index) => '$index'));
      expect(requests.last.multi, isTrue);
    });

    test('the progressive mcp tool lists live servers and their tools',
        () async {
      var servers = <McpServerSummary>[
        const McpServerSummary(id: 'docs', name: 'Docs', enabled: true),
      ];
      var entries = [_entry('mcp_docs_search')];
      final mcp = progressiveMcpTool(
        servers: () => servers,
        tools: () => entries,
        call: (_, __) async => '',
      )!;
      servers = const [
        McpServerSummary(id: 'off', name: 'Disabled', enabled: false)
      ];
      entries = [];
      expect(await mcp.run({'action': 'list'}),
          isNot(contains('mcp_docs_search')));
      servers = const [
        McpServerSummary(id: 'docs', name: 'Docs', enabled: true)
      ];
      entries = [_entry('mcp_docs_search')];
      expect(await mcp.run({'action': 'list', 'server': 'missing'}),
          contains('No MCP tool matches'));
      expect(await mcp.run({'action': 'inspect', 'tool': 'mcp_docs_search'}),
          contains('"tool": "mcp_docs_search"'));
    });

    test('fetch sends the original headers and returns readable, bounded text',
        () async {
      var html =
          '<HEAD><title>hidden</title></HEAD><script>bad\ntext</script><!--comment--><p>Hello&nbsp;&amp; <b>world</b></p>';
      var requests = 0;
      final fetch = fetchUrlTool(
        fetchPage: _fetchPage((url, headers) async {
          requests++;
          expect(url, Uri.parse('https://example.org/page'));
          expect(headers, {'User-Agent': 'Mozilla/5.0 (Android)'});
          return (statusCode: 200, body: html);
        }),
      ).run;
      expect(await fetch({'url': 'file:///page'}),
          'Error: only http and https urls can be fetched.');
      expect(requests, 0);
      expect(
          await fetch({'url': ' https://example.org/page '}), 'Hello & world');
      html = 'x' * 21000;
      for (final (limit, expected) in [
        (null, 6000),
        ('20', 500),
        (21001, 20000)
      ]) {
        expect(
            await fetch(
                {'url': 'https://example.org/page', 'max_chars': limit}),
            '${'x' * expected}\n\n[truncated, 21000 characters in total]');
      }
    });

    test('fetch returns the original status and transport errors', () async {
      final fetch = fetchUrlTool(
        fetchPage: _fetchPage(
            (_, __) async => (statusCode: 404, body: 'unused')),
      );
      final result = await executeReplyTool(
          _call(fetch.name, {'url': 'http://example.org'}),
          {fetch.name: fetch});
      expect(result.result, 'Error: the page answered 404.');
      expect(result.isError, isFalse);
      final broken = fetchUrlTool(
        fetchPage: _fetchPage((_, __) async => throw StateError('offline')),
      );
      expect(
          await broken.run({'url': 'https://example.org'}),
          'Error: Bad state: offline');
    });

    testWidgets('fetch times out at 20 seconds', (tester) async {
      final page = Completer<({int statusCode, String body})>();
      final fetch = fetchUrlTool(
        fetchPage: _fetchPage((_, __) => page.future),
      );
      String? text;
      final pending = fetch
          .run({'url': 'https://example.org'}).then((result) => text = result);
      await tester.pump(const Duration(seconds: 19));
      expect(text, isNull);
      await tester.pump(const Duration(seconds: 1));
      expect(await pending, startsWith('Error: TimeoutException'));
    });
  });

  group('executeReplyTool', () {
    test('rejects unknown tools before resolving permissions', () async {
      final result = await executeReplyTool(
        _call('missing'),
        {},
        permFor: (_, {required external}) =>
            throw StateError('permission must not run'),
      );
      expect(result.callId, 'call-1');
      expect(result.name, 'missing');
      expect(result.isError, isTrue);
      expect(result.result, 'Error: unknown tool missing.');
    });

    test('does not run a denied tool or ask for approval', () async {
      var runs = 0;
      var asks = 0;
      final result = await executeReplyTool(
        _call('builtin'),
        {'builtin': HTool('builtin', '', {}, (_) async => '${++runs}')},
        permFor: (name, {required external}) {
          expect(name, 'builtin');
          expect(external, isFalse);
          return ToolPerm.deny;
        },
        askHandler: (_, __) async {
          asks++;
          return true;
        },
      );
      expect(result.isError, isTrue);
      expect(
          result.result,
          startsWith(
              'Permission denied: the user has forbidden the tool "builtin".'));
      expect(runs, 0);
      expect(asks, 0);
    });

    test('MCP defaults to ask and fails closed when headless or rejected',
        () async {
      var runs = 0;
      final table = {
        'external':
            HTool('external', '', {}, (_) async => '${++runs}', external: true)
      };
      final call = _call('external');
      final headless = await executeReplyTool(call, table,
          permFor: (_, {required external}) => null);
      expect(headless.isError, isTrue);
      expect(headless.result,
          'The user did not approve the tool "external" (nobody is looking at the app right now). Do not retry it.');
      final declined = await executeReplyTool(call, table,
          askHandler: (_, __) async => false);
      expect(declined.isError, isTrue);
      expect(declined.result,
          'The user did not approve the tool "external". Do not retry it.');
      expect(runs, 0);

      final allowed = await executeReplyTool(call, table,
          permFor: (_, {required external}) {
        expect(external, isTrue);
        return ToolPerm.allow;
      });
      expect(allowed.isError, isFalse);
      expect(runs, 1);
    });

    test('waits for explicit approval before invoking a tool once', () async {
      final approval = Completer<bool>();
      final args = <String, dynamic>{'text': 'sample'};
      final events = <String>[];
      final tool = HTool('builtin', '', {}, (input) async {
        expect(input, same(args));
        events.add('run');
        return 'ok';
      });
      final pending = executeReplyTool(
        _call(tool.name, args),
        {tool.name: tool},
        permFor: (_, {required external}) => ToolPerm.ask,
        askHandler: (name, input) {
          expect(name, tool.name);
          expect(input, same(args));
          events.add('ask');
          return approval.future;
        },
      );
      expect(events, ['ask']);
      approval.complete(true);
      final result = await pending;
      expect(events, ['ask', 'run']);
      expect(result.callId, 'call-1');
      expect(result.name, tool.name);
      expect(result.result, 'ok');
      expect(result.isError, isFalse);
    });

    test('reports tool exceptions as error results', () async {
      final tool =
          HTool('broken', '', {}, (_) async => throw StateError('offline'));
      final result =
          await executeReplyTool(_call(tool.name), {tool.name: tool});
      expect(result.result, 'Error: Bad state: offline');
      expect(result.isError, isTrue);
    });

    for (final (name, cap) in [
      ('builtin', const Duration(minutes: 1)),
      ('ask', const Duration(hours: 1)),
      ('exec_command', const Duration(hours: 1)),
      ('write_stdin', const Duration(hours: 1)),
    ]) {
      testWidgets('$name respects its tool timeout', (tester) async {
        final tool = HTool(name, '', {}, (_) => Completer<String>().future);
        ToolResultPart? outcome;
        final pending = executeReplyTool(_call(name), {name: tool})
            .then((result) => outcome = result);
        await tester.pump(cap - const Duration(milliseconds: 1));
        expect(outcome, isNull);
        await tester.pump(const Duration(milliseconds: 1));
        final result = await pending;
        expect(result.isError, isTrue);
        expect(result.result, startsWith('Error: TimeoutException'));
      });
    }
  });
}

import 'dart:async';

import 'package:paradise/data/ai/errors.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/conversation/ask_tool.dart' show askQuestionTool;
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/mcp_tool.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/conversation/reply_tool_executor.dart';
import 'package:paradise/data/human/engine/human_live_context.dart';
import 'package:paradise/data/human/hub.dart';
import 'package:paradise/data/human/tools/companion_schedule_tools.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/tool_center.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  test('ToolCenter persists permissions independently of HumanHub', () async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final center = ToolCenter.load(sp);
    expect(center.permFor('send_card', external: false), ToolPerm.allow);
    expect(center.permFor('mcp_search', external: true), ToolPerm.ask);
    center.setPerm('send_card', ToolPerm.ask);
    center.setPerm('mcp_search', ToolPerm.deny);

    final reloaded = ToolCenter.load(sp);
    expect(reloaded.permFor('send_card', external: false), ToolPerm.ask);
    expect(reloaded.permFor('mcp_search', external: true), ToolPerm.deny);
    expect(permOf(null), ToolPerm.allow);
    expect(permOf('unknown'), ToolPerm.allow);
  });

  test('disabling preserves the ask policy across reload and re-enable',
      () async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final center = ToolCenter.load(sp);
    center.setAskBeforeUse('mcp_search', true, external: true);
    center.setEnabled('mcp_search', false, external: true);
    final disabled = ToolCenter.load(sp);
    expect(disabled.permFor('mcp_search', external: true), ToolPerm.deny);
    disabled.setEnabled('mcp_search', true, external: true);
    expect(ToolCenter.load(sp).permFor('mcp_search', external: true),
        ToolPerm.ask);
  });

  group('shared tools', () {
    test('assembler omits denied tools and the tool prompt when none remain',
        () {
      final caps = const CapabilityAssembler().assemble(
        switches: const CapabilitySwitches(),
        inputs: CapabilityInputs(
            baseTools: [HTool('send_card', '', {}, (_) async => '')]),
        permFor: (_, {required external}) => ToolPerm.deny,
      );
      expect(caps.tools, isEmpty);
      expect(caps.staticPrompt, isEmpty);
    });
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
      final ask = askQuestionTool((_, __, {required multi}) async => 'answer');
      final workspace = HTool('exec_command', '', {}, (_) async => 'ok');
      final skill = HTool('read_skill', '', {}, (_) async => 'skill');
      final caps = const CapabilityAssembler().assemble(
        switches: const CapabilitySwitches(
          workspaceEnabled: true,
          skillsEnabled: true,
        ),
        inputs: CapabilityInputs(
          baseTools: [send, ask],
          workspaceTools: [workspace],
          mcpTool: mcp,
          skillTool: skill,
          skillsPrompt: 'skills',
        ),
      );
      expect(caps.tools.map((tool) => tool.name), [
        'ask',
        'exec_command',
        'mcp',
        'read_skill',
        'send_card',
      ]);
      expect(ask.required, ['question', 'options']);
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

    test('formatCurrentClock formats compact date, weekday, and offset', () {
      final nowMs = DateTime(2026, 12, 8, 12, 30).millisecondsSinceEpoch;
      final text = formatCurrentClock(nowMs);
      expect(text, startsWith('2026-12-08 12:30 (Tue, UTC'));
    });

    test('remind tool accepts human-readable clock/ISO times and minutes',
        () async {
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      final hub = await HumanHub.load(sp);
      final now = DateTime(2026, 12, 15, 20, 0).millisecondsSinceEpoch;
      final chat =
          Chat(id: 'c1', persona: Persona(name: 'Ada', prompt: 'p', color: 1));
      final remind =
          companionRemindTools(chat: chat, hub: hub, nowMs: () => now).single;

      // Clock time earlier than 20:00 resolves to tomorrow 08:30.
      final resAt = await remind.run({
        'action': 'set',
        'at': '08:30',
        'note': 'Morning standup',
      });
      expect(resAt, contains('2026-12-16 08:30'));
      expect(hub.scheduler.open(chatId: 'c1'), hasLength(1));

      // Minutes from now.
      final resMin = await remind.run({
        'action': 'set',
        'in_minutes': 45,
        'note': 'Drink water',
      });
      expect(resMin, contains('2026-12-15 20:45'));
      expect(hub.scheduler.open(chatId: 'c1'), hasLength(2));

      // Cancel by id.
      final id = hub.scheduler.open(chatId: 'c1').first.id;
      expect(
        await remind.run({'action': 'cancel', 'id': id}),
        'Cancelled $id.',
      );
      expect(hub.scheduler.open(chatId: 'c1'), hasLength(1));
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
  });

  group('executeReplyTool', () {
    test('preserves a tool error result through the reply boundary', () async {
      final result = await executeReplyTool(
        _call('exec_command'),
        {
          'exec_command': HTool.rich(
            'exec_command',
            '',
            {},
            (_) async => const ToolRunResult('exit 2', isError: true),
          ),
        },
      );
      expect(result.result, 'exit 2');
      expect(result.isError, isTrue);
    });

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

    test('cancellation releases approval and prevents a late tool start',
        () async {
      final token = AiCancel();
      final approval = Completer<bool>();
      var ran = false;
      final tool = HTool('approved', '', {}, (_) async {
        ran = true;
        return 'late';
      });
      final pending = executeReplyTool(_call(tool.name), {tool.name: tool},
          cancel: token,
          permFor: (_, {required external}) => ToolPerm.ask,
          askHandler: (_, __) => approval.future);
      token.cancel();
      expect((await pending).isError, true);
      approval.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(ran, false);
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

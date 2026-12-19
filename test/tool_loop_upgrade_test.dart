import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/conversation/loop_compaction.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/conversation/reply_tool_executor.dart';
import 'package:paradise/data/conversation/tool_concurrency.dart';
import 'package:paradise/data/conversation/tool_loop.dart';

class _ScriptedModel implements ConversationModel {
  _ScriptedModel(this.steps);

  final List<
      Future<ConversationPass> Function(
        List<ChatTurn> turns,
        List<ToolSpec> tools,
        Future<List<ChatTurn>?> Function(ModelRef?)? onCompact,
      )> steps;
  final requests = <List<ChatTurn>>[];
  final toolLists = <List<ToolSpec>>[];

  @override
  String? unavailableReason() => null;

  @override
  Future<ConversationPass> runPass({
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required AiCancel cancel,
    required void Function(String) onText,
    void Function(String)? onReasoning,
    Future<List<ChatTurn>?> Function(ModelRef?)? onCompact,
  }) async {
    final snapshot = [
      for (final turn in messages)
        ChatTurn(turn.role, [...turn.content], sourceId: turn.sourceId),
    ];
    requests.add(snapshot);
    toolLists.add(tools);
    final step = steps[requests.length - 1];
    return step(messages, tools, onCompact);
  }
}

ToolCallPart _call(String id, String name, [Map<String, dynamic>? args]) =>
    ToolCallPart(id: id, name: name, args: args ?? const {});

Future<ToolLoopResult> _run(
  _ScriptedModel model, {
  required List<ChatTurn> turns,
  required List<HTool> tools,
  int maxPass = 8,
  bool enableWrapUp = true,
  bool Function(ToolCallPart, HTool?)? canRunInParallel,
  Future<String?> Function()? pollSteering,
  Future<List<ChatTurn>?> Function(ModelRef?)? compact,
  Future<void> Function(AgentLoopEvent)? onEvent,
  int? contextWindowTokens,
}) {
  return runToolLoop(
    model: model,
    cancel: AiCancel(),
    maxPass: maxPass,
    system: 'system',
    turns: turns,
    tools: tools,
    onText: (_) async {},
    endReasoning: () async {},
    compact: compact ?? (_) async => null,
    executeTool: (call, table) async =>
        ToolResultPart(callId: call.id, name: call.name, result: 'ok:${call.id}'),
    onPass: (pass) async => !pass.hasCalls,
    enableWrapUp: enableWrapUp,
    canRunInParallel: canRunInParallel,
    pollSteering: pollSteering,
    onEvent: onEvent,
    contextWindowTokens: contextWindowTokens,
  );
}

void main() {
  test('compaction keeps the in-flight assistant and tool turns', () async {
    late List<ChatTurn> live;
    final model = _ScriptedModel([
      (_, __, ___) async => const ConversationPass(toolCalls: [
            ToolCallPart(id: '1', name: 'lookup', args: <String, dynamic>{}),
          ]),
      (turns, _, onCompact) async {
        live = await onCompact?.call(null) ?? turns;
        return const ConversationPass(text: 'done');
      },
    ]);
    final turns = <ChatTurn>[
      const ChatTurn('user', [TextPart('question')]),
    ];
    final result = await _run(
      model,
      turns: turns,
      tools: [HTool('lookup', '', {}, (_) async => 'tool answer')],
      compact: (_) async => [
        const ChatTurn('user', [TextPart('compacted history')]),
        const ChatTurn('user', [TextPart('question')]),
      ],
    );

    expect(result.toolRuns, 1);
    expect(live, hasLength(4));
    expect(live[0].content.whereType<TextPart>().single.text,
        'compacted history');
    expect(live[2].content.whereType<ToolCallPart>().single.name, 'lookup');
    expect(live[3].content.whereType<ToolResultPart>().single.result,
        'ok:1');
  });

  test('micro compaction folds old output and leaves the newest two rounds',
      () {
    ChatTurn toolTurn(String id) => ChatTurn('tool', [
          ToolResultPart(
            callId: id,
            name: 'lookup',
            result: '$id:${'x' * 20000}',
            images: const [ImagePart('data', 'image/png')],
          ),
        ]);
    final turns = [
      toolTurn('one'),
      toolTurn('two'),
      toolTurn('three'),
      toolTurn('four'),
    ];
    final report = microCompactInFlight(turns, keepRecentRounds: 2);
    expect(report.foldedResults, 2);
    expect(report.savedChars, greaterThan(30000));
    final folded = report.turns
        .take(2)
        .map((t) => t.content.whereType<ToolResultPart>().single);
    expect(folded.first.result, contains('[folded earlier tool output]'));
    expect(folded.first.callId, 'one');
    expect(folded.first.result, contains('1 image(s) omitted'));
    expect(folded.first.result, contains('tool call one'));
    expect(folded.last.callId, 'two');
    expect(
      report.turns[2].content.whereType<ToolResultPart>().single.result,
      turns[2].content.whereType<ToolResultPart>().single.result,
    );
    expect(
      report.turns[3].content.whereType<ToolResultPart>().single.result,
      turns[3].content.whereType<ToolResultPart>().single.result,
    );
  });

  test('steering skips the rest of a batch and injects a user turn', () async {
    final model = _ScriptedModel([
      (_, __, ___) async => const ConversationPass(toolCalls: [
            ToolCallPart(id: 'a', name: 'lookup_a', args: <String, dynamic>{}),
            ToolCallPart(id: 'b', name: 'lookup_b', args: <String, dynamic>{}),
          ]),
      (turns, _, __) async {
        final toolTurn =
            turns.lastWhere((turn) => turn.role == 'tool');
        final results = toolTurn.content.whereType<ToolResultPart>().toList();
        expect(results, hasLength(2));
        expect(results.last.result, contains('Skipped because'));
        expect(turns.last.role, 'user');
        expect(turns.last.content.whereType<TextPart>().single.text,
            'do this instead');
        return const ConversationPass(text: 'turned');
      },
    ]);
    var polls = 0;
    final result = await _run(
      model,
      turns: [const ChatTurn('user', [TextPart('go')])],
      tools: [
        HTool('lookup_a', '', {}, (_) async => 'a'),
        HTool('lookup_b', '', {}, (_) async => 'b'),
      ],
      pollSteering: () async => ++polls == 1 ? 'do this instead' : null,
    );
    expect(result.toolRuns, 1);
    expect(result.steeringCount, 1);
  });

  test('adjacent read-only calls run together, writes are barriers, order holds',
      () async {
    final started = <String>[];
    final gate = Completer<void>();
    final bothStarted = Completer<void>();
    final model = _ScriptedModel([
      (_, __, ___) async => const ConversationPass(toolCalls: [
            ToolCallPart(id: 'a', name: 'web_search', args: <String, dynamic>{}),
            ToolCallPart(id: 'b', name: 'view_image', args: <String, dynamic>{}),
            ToolCallPart(
                id: 'c', name: 'exec_command', args: <String, dynamic>{}),
            ToolCallPart(id: 'd', name: 'web_search', args: <String, dynamic>{}),
          ]),
      (turns, _, __) async {
        final results = turns
            .lastWhere((turn) => turn.role == 'tool')
            .content
            .whereType<ToolResultPart>()
            .map((part) => part.result)
            .toList();
        expect(results, ['ok:a', 'ok:b', 'ok:c', 'ok:d']);
        return const ConversationPass(text: 'done');
      },
    ]);
    final tools = [
      HTool('web_search', '', {}, (_) async => 'results'),
      HTool('view_image', '', {}, (_) async => 'image'),
      HTool('exec_command', '', {}, (_) async => 'command'),
    ];

    final loop = runToolLoop(
      model: model,
      cancel: AiCancel(),
      maxPass: 4,
      system: 'system',
      turns: [const ChatTurn('user', [TextPart('go')])],
      tools: tools,
      onText: (_) async {},
      endReasoning: () async {},
      compact: (_) async => null,
      executeTool: (call, table) async {
        started.add(call.name);
        if (started.length == 2 && !bothStarted.isCompleted) {
          bothStarted.complete();
        }
        if (call.id == 'a' || call.id == 'b') {
          await gate.future;
        } else if (call.id == 'c') {
          expect(started, containsAll(['web_search', 'view_image']));
        }
        return ToolResultPart(callId: call.id, name: call.name, result: 'ok:${call.id}');
      },
      onPass: (pass) async => !pass.hasCalls,
    );
    await bothStarted.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () => fail('tools did not start: $started'),
    );
    expect(started, ['web_search', 'view_image']);
    gate.complete();
    final result = await loop;
    expect(started, ['web_search', 'view_image', 'exec_command', 'web_search']);
    expect(result.toolRuns, 4);
  });

  test('maxPass ends with a cache-identical wrap-up pass, not a silent cut',
      () async {
    final events = <AgentLoopEvent>[];
    final model = _ScriptedModel([
      (_, __, ___) async => const ConversationPass(toolCalls: [
            ToolCallPart(id: '1', name: 'lookup', args: <String, dynamic>{}),
          ]),
      (_, tools, __) async {
        expect(tools.map((tool) => tool.name), ['lookup']);
        return const ConversationPass(text: 'finished what I could');
      },
    ]);
    final result = await _run(
      model,
      turns: [const ChatTurn('user', [TextPart('go')])],
      tools: [HTool('lookup', '', {}, (_) async => 'answer')],
      maxPass: 1,
      onEvent: (event) async => events.add(event),
    );
    expect(result.wrappedUp, isTrue);
    expect(result.passes, 2);
    expect(model.toolLists.last.map((tool) => tool.name), ['lookup']);
    expect(
      events.whereType<LoopPassStart>().map((event) => event.isWrapUp),
      [false, true],
    );
  });

  test('three identical errors add one soft note; a success resets the chain',
      () async {
    final errorModel = _ScriptedModel([
      for (var i = 0; i < 3; i++)
        (_, __, ___) async => ConversationPass(toolCalls: [
              ToolCallPart(
                id: '$i',
                name: 'lookup',
                args: const {'q': 'same'},
              ),
            ]),
      (_, __, ___) async => const ConversationPass(text: 'done'),
    ]);
    final result = await runToolLoop(
      model: errorModel,
      cancel: AiCancel(),
      maxPass: 8,
      system: 'system',
      turns: [const ChatTurn('user', [TextPart('go')])],
      tools: [HTool('lookup', '', {}, (_) async => 'unused')],
      onText: (_) async {},
      endReasoning: () async {},
      compact: (_) async => null,
      executeTool: (call, table) async => ToolResultPart(
        callId: call.id,
        name: call.name,
        result: 'same failure',
        isError: true,
      ),
      onPass: (pass) async => !pass.hasCalls,
    );
    expect(result.toolRuns, 3);
    final finalToolTurn =
        errorModel.requests.last.lastWhere((turn) => turn.role == 'tool');
    final results = finalToolTurn.content.whereType<ToolResultPart>().toList();
    expect(results.last.result, contains('three times in a row'));
    final previousResults = errorModel.requests[2]
        .lastWhere((turn) => turn.role == 'tool')
        .content
        .whereType<ToolResultPart>();
    expect(previousResults.first.result, isNot(contains('three times in a row')));
  });

  test('identical successful polling results never trigger the error note',
      () async {
    final model = _ScriptedModel([
      for (var i = 0; i < 4; i++)
        (_, __, ___) async => ConversationPass(toolCalls: [
              ToolCallPart(
                id: '$i',
                name: 'write_stdin',
                args: const {'session_id': 'same'},
              ),
            ]),
      (_, __, ___) async => const ConversationPass(text: 'done'),
    ]);
    await runToolLoop(
      model: model,
      cancel: AiCancel(),
      maxPass: 8,
      system: 'system',
      turns: [const ChatTurn('user', [TextPart('go')])],
      tools: [HTool('write_stdin', '', {}, (_) async => 'unused')],
      onText: (_) async {},
      endReasoning: () async {},
      compact: (_) async => null,
      executeTool: (call, table) async => ToolResultPart(
        callId: call.id,
        name: call.name,
        result: 'still running',
      ),
      onPass: (pass) async => !pass.hasCalls,
    );
    final text = model.requests.last
        .where((turn) => turn.role == 'tool')
        .expand((turn) => turn.content)
        .whereType<ToolResultPart>()
        .map((part) => part.result)
        .join('\n');
    expect(text, isNot(contains('three times in a row')));
  });

  test('finishReason length reaches the loop result', () async {
    final model = _ScriptedModel([
      (_, __, ___) async => const ConversationPass(
            text: 'cut',
            finishReason: 'length',
          ),
    ]);
    final result = await _run(
      model,
      turns: [const ChatTurn('user', [TextPart('go')])],
      tools: const [],
      maxPass: 1,
    );
    expect(result.finishReason, 'length');
  });

  test('a later final-text finishReason replaces the tool_calls round reason',
      () async {
    final model = _ScriptedModel([
      (_, __, ___) async => const ConversationPass(
            finishReason: 'tool_calls',
            toolCalls: [
              ToolCallPart(
                id: '1',
                name: 'lookup',
                args: <String, dynamic>{},
              ),
            ],
          ),
      (_, __, ___) async => const ConversationPass(
            text: 'the answer was cut',
            finishReason: 'length',
          ),
    ]);
    final result = await _run(
      model,
      turns: [const ChatTurn('user', [TextPart('go')])],
      tools: [HTool('lookup', '', {}, (_) async => 'result')],
    );
    expect(result.finishReason, 'length');
  });

  test('tool output truncation keeps head and tail and is idempotent', () {
    final text = 'H' * 11000 + 'T' * 9000;
    final cut = truncateToolOutput(text, maxOutputChars: 1000);
    expect(cut.length, lessThan(1100));
    expect(cut, startsWith('H'));
    expect(cut, contains('...[truncated '));
    expect(cut, endsWith('T'));
    expect(truncateToolOutput(cut, maxOutputChars: 1000), cut);
  });

  test('read-only allow-list excludes writes and approvals', () {
    final call = _call('1', 'view_image');
    expect(
      isReadOnlyParallelSafe(call, HTool('view_image', '', {}, (_) async => ''),
          needsApproval: false),
      isTrue,
    );
    expect(
      isReadOnlyParallelSafe(call, HTool('view_image', '', {}, (_) async => ''),
          needsApproval: true),
      isFalse,
    );
    expect(
      isReadOnlyParallelSafe(
          _call('2', 'exec_command'), HTool('exec_command', '', {}, (_) async => ''),
          needsApproval: false),
      isFalse,
    );
    expect(
      isReadOnlyParallelSafe(
          _call('3', 'mcp', {'action': 'call'}),
          HTool('mcp', '', {}, (_) async => ''),
          needsApproval: false),
      isFalse,
    );
  });

  test('microCompactInFlight ignores non-positive windows and scales for small windows',
      () {
    List<ChatTurn> threeToolRounds(int charsEach) => [
          for (var i = 0; i < 3; i++) ...[
            ChatTurn('assistant', [_call('$i', 'lookup')]),
            ChatTurn('tool', [
              ToolResultPart(
                callId: '$i',
                name: 'lookup',
                result: 'r' * charsEach,
              ),
            ]),
          ],
        ];

    final turns = threeToolRounds(1200);
    expect(
      microCompactInFlight(turns, contextWindowTokens: 0).changed,
      isFalse,
      reason: 'unknown context window (0) must fall back to hardTriggerChars',
    );
    expect(
      microCompactInFlight(turns, contextWindowTokens: -1).changed,
      isFalse,
    );
    final folded = microCompactInFlight(turns, contextWindowTokens: 1000);
    expect(folded.changed, isTrue,
        reason: 'small window (1000 tokens -> 2600 chars) folds older tool output early');
    expect(folded.foldedResults, 1);
  });
}

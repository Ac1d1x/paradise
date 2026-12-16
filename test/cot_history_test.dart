import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart'
    show ReasoningPart, TextPart, ToolResultPart, partsToText;
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/ai/schema.dart' show ModelCaps;
import 'package:paradise/data/conversation/conversation_history.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/conversation/tool_loop.dart';
import 'package:paradise/data/models.dart';

class _Model implements ConversationModel {
  _Model(this.steps);

  final List<ConversationPass Function(List<ChatTurn> turns)> steps;
  final requests = <List<ChatTurn>>[];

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
        ChatTurn(turn.role, [...turn.content], sourceId: turn.sourceId)
    ];
    requests.add(snapshot);
    return steps[requests.length - 1](snapshot);
  }
}

void main() {
  test('reasoning stays inside the current tool round', () async {
    final model = _Model([
      (_) => const ConversationPass(
            reasoningParts: [ReasoningPart('private plan')],
            toolCalls: [
              ToolCallPart(id: '1', name: 'lookup', args: <String, dynamic>{}),
            ],
          ),
      (turns) {
        final assistant = turns.lastWhere((turn) => turn.role == 'assistant');
        final reasoning = assistant.content.whereType<ReasoningPart>();
        expect(reasoning.map((part) => part.text), ['private plan']);
        return const ConversationPass(text: 'done');
      },
    ]);
    final tool = HTool('lookup', '', {}, (_) async => 'result');
    final turns = <ChatTurn>[
      ChatTurn('user', const [TextPart('question')]),
    ];
    final result = await runToolLoop(
      model: model,
      cancel: AiCancel(),
      maxPass: 4,
      system: 'system',
      turns: turns,
      tools: [tool],
      onText: (_) async {},
      endReasoning: () async {},
      compact: (_) async => null,
      executeTool: (call, table) async =>
          ToolResultPart(callId: call.id, name: call.name, result: 'ok'),
      onPass: (pass) async => !pass.hasCalls,
    );
    expect(result.toolRuns, 1);
    // The live loop carries the reasoning for the protocol, but the stored
    // history that feeds the NEXT user turn never sees it.
    final stored = Chat(
      id: 'c',
      persona: Persona(name: 'A', prompt: '', color: 0),
      msgs: [
        Msg(id: 'u1', out: true, text: 'question', time: 1),
        Msg(id: 'a1', out: false, text: 'done', time: 2),
        Msg(
            id: 'tr1',
            out: false,
            text: 'private plan',
            time: 3,
            service: true,
            kind: MsgKind.trace),
      ],
    );
    final items = conversationHistoryItems(stored.msgs,
        stickerMeaning: (_) => '');
    final rebuilt = await buildConversationTurns(
      items: items,
      messages: stored.msgs,
      checkpoint: null,
      capabilities: const ModelCaps(),
      historyImages: 0,
      injectDepth: (_) {},
      contextWindow: () => null,
    );
    final text = rebuilt.map((turn) => partsToText(turn.content)).join('\n');
    expect(text, contains('question'));
    expect(text, contains('done'));
    expect(text, isNot(contains('private plan')));
  });
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/ai/provider_types.dart' show ProviderKind;
import 'package:paradise/data/conversation/plain_reply.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/models.dart';

void main() {
  late Chat chat;
  late AiCancel cancel;
  late List<String> notices;

  setUp(() {
    chat =
        Chat(id: 'chat', persona: Persona(name: 'Test', prompt: '', color: 0));
    cancel = AiCancel();
    notices = [];
  });

  Future<void> reply(
    ConversationModel model, {
    List<HTool> tools = const [],
    CharacterPacing? pacing,
  }) =>
      runPlainReply(
        chat: chat,
        model: model,
        cancel: cancel,
        maxPass: 2,
        prepare: () async => (
          system: 'Test',
          turns: [
            ChatTurn('user', [const TextPart('Hello')])
          ],
          tools: tools,
        ),
        compact: (_) async => null,
        executeTool: (call, table) async => ToolResultPart(
          callId: call.id,
          name: call.name,
          result: await table[call.name]!.run(call.args),
        ),
        append: (text, {required streaming}) {
          final message = Msg(
              id: 'reply-${chat.msgs.length}',
              out: false,
              text: text,
              time: 0,
              streaming: streaming);
          chat.msgs.add(message);
          return message;
        },
        advance: (from, to) {},
        notice: notices.add,
        endReasoning: () {},
        pacing: pacing,
      );

  test('agent tool results feed the next pass and text paints in one message',
      () async {
    var passes = 0;
    final model = _ScriptedModel((messages, tools, onText) {
      expect(tools.single.name, 'lookup');
      if (++passes == 1) {
        return const ConversationPass(
          reasoningParts: [
            ReasoningPart('I should look it up',
                providerKind: ProviderKind.openaiChat)
          ],
          toolCalls: [ToolCallPart(id: 'lookup-1', name: 'lookup', args: {})],
        );
      }
      expect(messages.map((turn) => turn.role), ['user', 'assistant', 'tool']);
      expect(
          messages[1]
              .content
              .whereType<ReasoningPart>()
              .single
              .text,
          'I should look it up');
      expect((messages.last.content.single as ToolResultPart).result, 'result');
      onText('First ');
      onText('answer');
      return const ConversationPass(text: 'First answer');
    });
    await reply(model,
        tools: [HTool('lookup', 'Look up a word', {}, (_) async => 'result')]);
    expect(passes, 2);
    expect(chat.msgs.single.text, 'First answer');
    expect(notices, isEmpty);
  });

  test('stopping while character bubbles wait completes without sending them',
      () async {
    final queued = Completer<void>();
    final model = _ScriptedModel((messages, tools, onText) {
      onText('First bubble.\nSecond bubble.');
      queued.complete();
      return const ConversationPass(text: 'First bubble.\nSecond bubble.');
    });
    final pending = reply(model,
        pacing: const CharacterPacing(
          stripMarkdown: false,
          firstBubbleDelayMs: 60000,
          bubbleGapScale: 1,
          jitter: 0,
        ));
    await queued.future;
    await Future<void>.delayed(Duration.zero);
    cancel.cancel();
    await pending.timeout(const Duration(seconds: 2));
    expect(chat.msgs, isEmpty);
    expect(notices, isEmpty);
  });
}

class _ScriptedModel implements ConversationModel {
  _ScriptedModel(this.script);

  final ConversationPass Function(
      List<ChatTurn>, List<ToolSpec>, void Function(String)) script;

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
    Future<void> Function(ChainNode?)? onCompact,
  }) async =>
      script(messages, tools, onText);
}

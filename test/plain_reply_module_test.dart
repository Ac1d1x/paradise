import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/ai/provider_types.dart' show ProviderKind;
import 'package:paradise/data/conversation/plain_reply.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/l10n/x.dart';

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

  test('the standard pipeline keeps one bubble even when text has newlines',
      () async {
    final model = _ScriptedModel((messages, tools, onText) {
      onText('First bubble.\nSecond bubble.');
      return const ConversationPass(text: 'First bubble.\nSecond bubble.');
    });
    await reply(model);
    expect(chat.msgs, hasLength(1));
    expect(chat.msgs.single.text, 'First bubble.\nSecond bubble.');
    expect(notices, isEmpty);
  });

  test('a length finish shows the gentle truncation notice', () async {
    final model = _ScriptedModel((messages, tools, onText) {
      onText('An answer cut short');
      return const ConversationPass(
        text: 'An answer cut short',
        finishReason: 'length',
      );
    });
    await reply(model);
    expect(notices, [L10n.current.loopOutputTruncated]);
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

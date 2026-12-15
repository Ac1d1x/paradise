import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart' show TextPart;
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/l10n/x.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Fake implements ProtocolClient {
  _Fake(this.respond);

  final Stream<StreamChunk> Function(ModelRequest) respond;
  final requests = <ModelRequest>[];

  @override
  Stream<StreamChunk> stream(ModelRequest request) {
    requests.add(request);
    return respond(request);
  }
}

_Fake _install(Stream<StreamChunk> Function(ModelRequest) respond) {
  final fake = _Fake(respond);
  protocolOverride = (_) => fake;
  return fake;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AiConfig config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    config = await AiConfig.load();
    addTearDown(config.dispose);
    addTearDown(() => protocolOverride = null);
    config.update((s) => s.copyWith(
          retry: const RetryPolicy(maxRetries: 0, retryIntervalMs: 0),
        ));
    config.addProvider(Provider(
      id: 'p',
      name: 'Test provider',
      baseUrl: 'https://example.test/v1',
      models: const [ModelEntry(id: 'primary'), ModelEntry(id: 'other')],
    ));
    config.saveApiKey('p', 'test-key');
  });

  GatewayConversationModel model({
    String providerId = '',
    String modelId = '',
    bool fallback = true,
    void Function(String)? onServing,
  }) =>
      GatewayConversationModel(
        gateway: config.gateway,
        sessionId: 'conversation',
        overrideProviderId: providerId,
        overrideModelId: modelId,
        allowFallback: fallback,
        onServing: onServing,
      );

  test('an empty pool reports the exact route failure without a request',
      () async {
    final fake = _install((_) => Stream.value(const StreamChunk.text('x')));
    final m = model();
    expect(m.unavailableReason(), L10n.current.aiSummaryNoNodes);

    final pass = await m.runPass(
      system: '',
      messages: const [],
      cancel: AiCancel(),
      onText: (_) {},
    );
    expect(pass.error?.kind, AiErrorKind.badRequest);
    expect(pass.error?.message, L10n.current.aiSummaryNoNodes);
    expect(pass.unavailableReason, L10n.current.aiSummaryNoNodes);
    expect(fake.requests, isEmpty);
  });

  test('a pooled model streams text, reasoning and tool calls', () async {
    config.addPoolEntry('p', 'primary');
    const call = ToolCallPart(id: 'c', name: 'lookup', args: {});
    final fake = _install((_) async* {
      yield const StreamChunk.reasoning('thinking');
      yield const StreamChunk.text('answer');
      yield const StreamChunk.tool(call);
      yield const StreamChunk.finish('tool_calls');
    });
    final served = <String>[];
    final text = StringBuffer();
    final thought = StringBuffer();
    final pass = await model(onServing: served.add).runPass(
      system: 'instructions',
      messages: const [
        ChatTurn('user', [TextPart('hi')])
      ],
      tools: const [ToolSpec(name: 'lookup', description: '', parameters: {})],
      cancel: AiCancel(),
      onText: text.write,
      onReasoning: thought.write,
    );
    expect(pass.error, isNull);
    expect(pass.text, 'answer');
    expect(text.toString(), 'answer');
    expect(thought.toString(), 'thinking');
    expect(pass.toolCalls.single.name, 'lookup');
    expect(pass.finishReason, 'tool_calls');
    expect(pass.reasoningParts.single.protocol, ApiProtocol.openaiChat);
    expect(pass.reasoningParts.single.sourceModel, 'primary');
    expect(served, ['primary']);
    expect(fake.requests.single.sessionId, 'conversation');
    expect(fake.requests.single.system, 'instructions');
    expect(config.requestLog.entries.single.kind, 'chat');
  });

  test('a persona override runs first and may or may not fall back', () async {
    config.addPoolEntry('p', 'primary');
    final order = <String>[];
    _install((req) async* {
      order.add(req.modelId);
      if (req.modelId == 'other') {
        throw const AiError(AiErrorKind.badRequest, 'nope', 400);
      }
      yield const StreamChunk.text('ok');
    });

    final withFallback = await model(providerId: 'p', modelId: 'other')
        .runPass(system: '', messages: const [], cancel: AiCancel(), onText: (_) {});
    expect(withFallback.text, 'ok');
    expect(order, ['other', 'primary']);

    order.clear();
    final strict = await model(providerId: 'p', modelId: 'other', fallback: false)
        .runPass(system: '', messages: const [], cancel: AiCancel(), onText: (_) {});
    expect(order, ['other']);
    expect(strict.error?.kind, AiErrorKind.badRequest);
  });

  test('overflow compacts once on the active model and retries', () async {
    config.addPoolEntry('p', 'primary');
    final messages = [
      const ChatTurn('user', [TextPart('long history')])
    ];
    final seen = <String>[];
    _install((req) async* {
      final text = (req.messages.single.content.single as TextPart).text;
      seen.add(text);
      if (text == 'long history') {
        throw const AiError(AiErrorKind.contextOverflow, 'too long', 400);
      }
      yield const StreamChunk.text('answer');
    });
    final compactedFor = <ModelRef?>[];
    final pass = await model().runPass(
      system: '',
      messages: messages,
      cancel: AiCancel(),
      onText: (_) {},
      onCompact: (ref) async {
        compactedFor.add(ref);
        messages
          ..clear()
          ..add(const ChatTurn('user', [TextPart('compact history')]));
      },
    );
    expect(pass.text, 'answer');
    expect(seen, ['long history', 'compact history']);
    expect(compactedFor.single?.modelId, 'primary');
    expect(compactedFor.single?.providerId, 'p');
  });

  test('cancelling mid-stream stops without falling through', () async {
    config.addPoolEntry('p', 'primary');
    config.addPoolEntry('p', 'other');
    final fake = _install((_) => Stream.fromIterable(const [
          StreamChunk.text('partial'),
          StreamChunk.text('not delivered'),
        ]));
    final cancel = AiCancel();
    final delivered = <String>[];
    final pass = await model().runPass(
      system: '',
      messages: const [],
      cancel: cancel,
      onText: (t) {
        delivered.add(t);
        cancel.cancel();
      },
    );
    expect(pass.error?.kind, AiErrorKind.aborted);
    expect(pass.text, 'partial');
    expect(delivered, ['partial']);
    expect(fake.requests, hasLength(1));
  });
}

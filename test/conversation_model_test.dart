import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/adapter.dart'
    show ProviderAdapter, StreamChunk, StreamRequest;
import 'package:paradise/data/ai/adapters.dart' show adapterOverride;
import 'package:paradise/data/ai/content.dart' show TextPart;
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/ai/provider_model.dart'
    show ModelParams, NetPolicy, Provider, ProviderKind;
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/l10n/x.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sessionId = 'conversation';
const _primary = ChainNode(
  id: 'primary',
  providerId: 'test-provider',
  modelId: 'primary-model',
);
const _fallback = ChainNode(
  id: 'fallback',
  providerId: 'test-provider',
  modelId: 'fallback-model',
  retries: 1,
);
const _missing = ChainNode(
  id: 'missing',
  providerId: 'missing-provider',
  modelId: 'missing-model',
);

class _Adapter implements ProviderAdapter {
  _Adapter(this.respond);

  final Stream<StreamChunk> Function(StreamRequest) respond;
  final requests = <StreamRequest>[];

  @override
  Stream<StreamChunk> stream(StreamRequest request) {
    requests.add(request);
    return respond(request);
  }
}

_Adapter _installAdapter(Stream<StreamChunk> Function(StreamRequest) respond) {
  final adapter = _Adapter(respond);
  adapterOverride = (_) => adapter;
  return adapter;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GatewayConversationModel', () {
    late AiConfig config;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      config = await AiConfig.load();
      addTearDown(config.dispose);
      addTearDown(() => adapterOverride = null);
      config.addProvider(
        Provider.defaults(id: _primary.providerId, name: 'Test provider'),
      );
      config.saveApiKey(_primary.providerId, 'test-api-key');
    });

    test('replans each pass and returns its exact route failure', () async {
      final adapter = _installAdapter(
        (_) => Stream.value(const StreamChunk.text('answer')),
      );
      var nodes = const [_primary];
      var nodeReads = 0;
      final ConversationModel model = GatewayConversationModel(
        gateway: config.gateway,
        nodes: () {
          nodeReads++;
          return nodes;
        },
        sessionId: _sessionId,
      );
      expect(model.unavailableReason(), isNull);

      nodes = const [_missing];
      final failure = await model.runPass(
        system: '',
        messages: const [],
        cancel: AiCancel(),
        onText: (_) {},
      );
      final reason = L10n.current.aiErrRouteProviderMissing(
        '${_missing.providerId} / ${_missing.modelId}',
      );
      expect(failure.unavailableReason, reason);
      expect(failure.error?.kind, AiErrorKind.badRequest);
      expect(failure.error?.message, reason);
      expect(adapter.requests, isEmpty);
      expect(nodeReads, 2);

      nodes = const [_fallback];
      final success = await model.runPass(
        system: '',
        messages: const [],
        cancel: AiCancel(),
        onText: (_) {},
      );
      expect(success.text, 'answer');
      expect(success.unavailableReason, isNull);
      expect(adapter.requests.single.model, _fallback.modelId);
      expect(nodeReads, 3);
    });

    test('reports attempts and compacts history on the active node', () async {
      const tools = [ToolSpec(name: 'lookup', description: '', parameters: {})];
      const call = ToolCallPart(id: 'call', name: 'lookup', args: {});
      final messages = [
        const ChatTurn('user', [TextPart('long history')])
      ];
      final cancel = AiCancel();
      final trace = <String>[];
      final compactedFor = <ChainNode?>[];
      final adapter = _installAdapter((request) async* {
        final text = (request.messages.single.content.single as TextPart).text;
        trace.add('request:${request.model}:$text');
        if (request.model == _primary.modelId) {
          throw const AiError(AiErrorKind.badRequest, 'rejected', 400);
        }
        if (text == 'long history') {
          throw const AiError(AiErrorKind.contextOverflow, 'too long');
        }
        yield const StreamChunk.reasoning('thinking');
        yield const StreamChunk.text('answer');
        yield const StreamChunk.tool(call);
      });
      final model = GatewayConversationModel(
        gateway: config.gateway,
        nodes: () => const [_missing, _primary, _fallback],
        sessionId: _sessionId,
        onServing: (modelId) => trace.add('serving:$modelId'),
      );

      final pass = await model.runPass(
        system: 'instructions',
        messages: messages,
        tools: tools,
        cancel: cancel,
        onText: (text) => trace.add('text:$text'),
        onReasoning: (text) => trace.add('reasoning:$text'),
        onCompact: (node) async {
          compactedFor.add(node);
          messages
            ..clear()
            ..add(const ChatTurn('user', [TextPart('compact history')]));
        },
      );

      expect(trace, [
        'serving:${_primary.modelId}',
        'request:${_primary.modelId}:long history',
        'serving:${_fallback.modelId}',
        'request:${_fallback.modelId}:long history',
        'request:${_fallback.modelId}:compact history',
        'reasoning:thinking',
        'text:answer',
      ]);
      expect(compactedFor.single, same(_fallback));
      expect(pass.error, isNull);
      expect(pass.unavailableReason, isNull);
      expect(pass.text, 'answer');
      expect(pass.toolCalls, [call]);
      expect(pass.reasoningParts.single.text, 'thinking');
      expect(pass.reasoningParts.single.providerKind, ProviderKind.openaiChat);
      expect(pass.reasoningParts.single.sourceProvider, _fallback.providerId);
      expect(pass.reasoningParts.single.sourceModel, _fallback.modelId);
      for (final request in adapter.requests) {
        expect(request.messages, same(messages));
        expect(request.tools, same(tools));
        expect(request.cancel, same(cancel));
        expect(request.system, 'instructions');
        expect(request.sessionId, _sessionId);
      }
      expect(config.requestLog.entries.map((entry) => entry.kind), [
        'chat',
        'chat',
        'chat',
      ]);
    });

    test('cancels a streaming pass without falling through', () async {
      final adapter = _installAdapter(
        (_) => Stream.fromIterable(const [
          StreamChunk.text('partial'),
          StreamChunk.text('not delivered'),
        ]),
      );
      final cancel = AiCancel();
      final delivered = <String>[];
      final model = GatewayConversationModel(
        gateway: config.gateway,
        nodes: () => const [_primary, _fallback],
        sessionId: _sessionId,
      );

      final pass = await model.runPass(
        system: '',
        messages: const [],
        cancel: cancel,
        onText: (text) {
          delivered.add(text);
          cancel.cancel();
        },
      );

      expect(pass.error?.kind, AiErrorKind.aborted);
      expect(pass.unavailableReason, isNull);
      expect(pass.text, 'partial');
      expect(delivered, ['partial']);
      expect(adapter.requests.single.model, _primary.modelId);
    });
  });

  group('conversationChain', () {
    test('a partial override keeps the enabled global chain in order', () {
      final chain = [_fallback, _missing.copyWith(enabled: false), _primary];
      for (final (providerId, modelId) in [
        (' ', _primary.modelId),
        (_primary.providerId, ' '),
      ]) {
        expect(
          conversationChain(
            chain,
            conversationId: _sessionId,
            providerId: providerId,
            modelId: modelId,
            allowFallback: false,
          ),
          [_fallback, _primary],
        );
      }
    });

    test('an override inherits enabled settings and only removes its pair', () {
      const params = ModelParams(temperature: 0.4);
      const net = NetPolicy.override(idleMs: 5000);
      final sameModelOtherProvider = ChainNode(
        id: 'other-provider',
        providerId: 'other-provider',
        modelId: _primary.modelId,
      );
      final chain = [
        _primary.copyWith(id: 'disabled', enabled: false),
        _fallback,
        _primary.copyWith(params: params, net: net),
        _primary.copyWith(id: 'duplicate'),
        sameModelOtherProvider,
      ];
      for (final allowFallback in [true, false]) {
        final resolved = conversationChain(
          chain,
          conversationId: _sessionId,
          providerId: ' ${_primary.providerId} ',
          modelId: ' ${_primary.modelId} ',
          allowFallback: allowFallback,
        );
        final override = resolved.first;
        expect(override.id, 'persona_$_sessionId');
        expect(override.providerId, _primary.providerId);
        expect(override.modelId, _primary.modelId);
        expect(override.enabled, isTrue);
        expect(override.retries, 1);
        expect(override.params, same(params));
        expect(override.net, same(net));
        expect(
          resolved.skip(1),
          allowFallback ? [_fallback, sameModelOtherProvider] : isEmpty,
        );
      }
    });
  });
}

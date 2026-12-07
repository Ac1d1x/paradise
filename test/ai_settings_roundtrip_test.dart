import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai_config.dart';

void main() {
  test('every settings field survives both readers and copies', () {
    final provider = Provider.defaults(
      id: 'custom',
      name: 'Custom',
      kind: ProviderKind.anthropic,
      baseUrl: 'https://example.test/v2',
      apiKeyRef: 'ref',
      modelsPath: '/list',
      chatPath: '/stream',
      imagesPath: '/image',
      speechPath: '/voice',
      authStyle: AuthStyle.googHeader,
      sessionHeader: 'X-Session',
      userAgent: 'ProviderUA',
      builtIn: true,
      relay: true,
      enabled: false,
      net: const NetPolicy.override(connectMs: 8000),
      models: const [
        ModelMeta(
            id: 'model',
            name: 'Model',
            contextWindow: 80000,
            maxOutput: 16000,
            vision: true,
            video: true,
            textToImage: true,
            reasoning: true,
            source: ModelSource.catalog)
      ],
    )
      ..extraHeaders = const [KeyValue('X-Extra', 'value')]
      ..extraBody = const [KeyValue('.nested.flag', 'yes')]
      ..modelsFetchedAt = 12
      ..modelsSource = ModelSource.api;
    const node = ChainNode(
        id: 'custom_node',
        providerId: 'custom',
        modelId: 'model',
        enabled: false,
        retries: 4,
        params: ModelParams(
            temperature: 1.2,
            maxOutput: 14000,
            topP: 0.8,
            reasoning: ReasoningEffort.low),
        net: NetPolicy.override(firstEventMs: 20000));
    final settings = AiSettings(
      providers: [provider],
      chain: [node],
      replyMode: ReplyMode.character,
      temperature: 0.7,
      maxOutput: 8192,
      firstBubbleDelayMs: 950,
      bubbleGapScale: 1.3,
      pacingJitter: 0.2,
      stripMarkdownInCharacterMode: false,
      compaction: const CompactionSettings(
          enabled: false,
          providerId: 'custom',
          modelId: 'model',
          targetChars: 2100,
          triggerRatio: 0.8),
      userAgent: 'GlobalUA',
      globalHeaders: const [KeyValue('X-Global', 'value')],
      imageProviderId: 'custom',
      imageModelId: 'image',
      imageSize: '1536x1024',
      historyImages: 6,
      cooldownEnabled: false,
      requestLogEnabled: false,
      net: const NetPolicy(
          connectMs: 17000,
          firstEventMs: 53000,
          idleMs: 120000,
          totalMs: 550000),
    );
    final wire = settings.toJson();
    expect(
        wire.keys,
        unorderedEquals([
          'schema',
          'providers',
          'chain',
          'replyMode',
          'temperature',
          'maxOutput',
          'firstBubbleDelayMs',
          'bubbleGapScale',
          'pacingJitter',
          'stripMarkdownInCharacterMode',
          'compaction',
          'userAgent',
          'globalHeaders',
          'imageProviderId',
          'imageModelId',
          'imageSize',
          'historyImages',
          'net',
          'cooldownEnabled',
          'requestLogEnabled',
        ]));
    expect(
        provider.toJson().keys,
        unorderedEquals([
          'id',
          'name',
          'kind',
          'baseUrl',
          'apiKeyRef',
          'modelsPath',
          'chatPath',
          'imagesPath',
          'speechPath',
          'authStyle',
          'sessionHeader',
          'userAgent',
          'extraHeaders',
          'extraBody',
          'models',
          'modelsFetchedAt',
          'modelsSource',
          'builtIn',
          'relay',
          'enabled',
          'net',
        ]));
    expect(
        node.toJson().keys,
        unorderedEquals([
          'id',
          'providerId',
          'modelId',
          'retries',
          'enabled',
          'params',
          'net'
        ]));
    expect(node.params.toJson().keys,
        unorderedEquals(['temperature', 'maxOutput', 'topP', 'reasoning']));
    expect(settings.net.toJson().keys,
        unorderedEquals(['connectMs', 'firstEventMs', 'idleMs', 'totalMs']));
    expect(AiSettings.fromJson(wire).toJson(), wire);
    expect(sanitizeAiSettings(wire).toJson(), wire);
    expect(
        settings.copyWith(
            providers: [provider.copy()], chain: [node.copyWith()]).toJson(),
        wire);
    expect(
        settings.net.merge(provider.net).merge(node.net).firstEventMs, 20000);
    expect(settings.net.merge(provider.net).merge(node.net).connectMs, 8000);
    expect(settings.net.merge(provider.net).merge(node.net).idleMs, 120000);
  });
}

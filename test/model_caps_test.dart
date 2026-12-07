import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/fetcher.dart';
import 'package:paradise/data/ai/model_id.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/registry.dart';

ModelMeta _m(String id, {bool vision = false, bool video = false}) => ModelMeta(
      id: id,
      name: id,
      contextWindow: 100000,
      maxOutput: 8000,
      vision: vision,
      textToImage: false,
      reasoning: false,
      source: ModelSource.manual,
      video: video,
    );

AiSettings _settings(List<ModelMeta> models, List<ChainNode> chain) => AiSettings(
      providers: [Provider.defaults(id: 'p1', name: 'P1', models: models)],
      chain: chain,
      replyMode: ReplyMode.full,
      temperature: 1,
      maxOutput: 0,
      firstBubbleDelayMs: 0,
      bubbleGapScale: 1,
      pacingJitter: 0.35,
      stripMarkdownInCharacterMode: false,
      compaction: const CompactionSettings(),
    );

void main() {
  test('video flag survives the settings json round trip', () {
    final m = _m('gemini-x', vision: true, video: true);
    final back = ModelMeta.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>);
    expect(back.video, isTrue);
    expect(back.vision, isTrue);
    // absent flag defaults to false so older settings blobs keep loading
    final legacy = ModelMeta.fromJson({'id': 'old', 'name': 'old', 'c': 100, 'max': 10, 'vision': true, 't2i': false, 'r': false, 'source': 'manual'});
    expect(legacy.video, isFalse);
  });

  test('chainCaps unions the enabled nodes and skips disabled ones', () {
    final s = _settings([
      _m('text-only'),
      _m('vision-model', vision: true),
      _m('av-model', vision: true, video: true),
    ], [
      ChainNode(id: 'n1', providerId: 'p1', modelId: 'text-only'),
      ChainNode(id: 'n2', providerId: 'p1', modelId: 'vision-model', enabled: false),
      ChainNode(id: 'n3', providerId: 'p1', modelId: 'av-model'),
    ]);
    final caps = chainCaps(s, s.chain);
    expect(caps.vision, isTrue);
    expect(caps.video, isTrue);
    // the disabled vision node alone must not widen the union
    final caps2 = chainCaps(s, [s.chain[0], s.chain[1]]);
    expect(caps2.any, isFalse);
  });

  test('chainCaps is empty when the chain is empty or unknown', () {
    final s = _settings([_m('m')], const []);
    expect(chainCaps(s, const []).any, isFalse);
    final s2 = _settings([], [const ChainNode(id: 'n', providerId: 'p1', modelId: 'missing')]);
    expect(chainCaps(s2, s2.chain).any, isFalse);
  });

  test('gemini ids guess video, image generation variants do not', () {
    expect(guessFromModelId('gemini-2.5-flash').video, isTrue);
    expect(guessFromModelId('gemini-3-pro').video, isTrue);
    expect(guessFromModelId('gemini-3.1-flash-image-preview').video, isFalse);
    expect(guessFromModelId('gpt-4o').video ?? false, isFalse);
    expect(guessFromModelId('deepseek-chat').vision ?? false, isFalse);
  });

  test('vision guessing follows the normalized version separators', () {
    for (final id in ['GPT_4.1-mini', 'llama-3.8', 'qwen2.5-vl-72b', 'ernie-4.5-turbo']) {
      expect(guessFromModelId(id).vision, isTrue, reason: id);
    }
    expect(guessFromModelId('gpt-4-128k').vision, isFalse);
  });

  test('reasoning thresholds compare major and minor without the patch or date', () {
    expect(guessFromModelId('claude-3.7.1-sonnet-20250514').reasoning, isTrue);
    expect(guessFromModelId('claude-3.5.9-sonnet').reasoning, isFalse);
    expect(guessFromModelId('gemini-2.10.1-pro').reasoning, isTrue);
    expect(guessFromModelId('gemini-2.0.9-flash-2025-01-01').reasoning, isFalse);
  });

  test('deepseek v4.1 and qwen vl/omni ids guess video', () {
    expect(guessFromModelId('deepseek-v4.1-flash').video, isTrue);
    expect(guessFromModelId('deepseek-v4p1-flash').video, isTrue);
    expect(guessFromModelId('deepseek-v4.1-flash').vision, isTrue);
    // v4 flash is image-vision only, no video understanding
    expect(guessFromModelId('deepseek-v4-flash').video ?? false, isFalse);
    expect(guessFromModelId('qwen2.5-vl-72b-instruct').video, isTrue);
    expect(guessFromModelId('qwen3-vl-plus').video, isTrue);
    expect(guessFromModelId('qwen3-omni-flash').video, isTrue);
    expect(guessFromModelId('qwen-plus').video ?? false, isFalse);
  });

  test('bundled catalog marks deepseek v4.1 flash video', () {
    // no warmed remote: the lookup must fall through to the bundled subset
    resetCatalog();
    final flash = enrich(_m('deepseek-flash'), 'deepseek');
    expect(flash.vision, isTrue);
    expect(flash.video, isTrue);
    final v4 = enrich(_m('deepseek-v4-flash'), 'deepseek');
    expect(v4.vision, isTrue);
    expect(v4.video, isFalse);
  });

  test('enrich fills video from the models.dev feed', () async {
    final feed = jsonEncode({
      'v': 2,
      'at': DateTime.now().millisecondsSinceEpoch,
      'data': {
        'google': {
          'name': 'Google',
          'models': {
            'gemini-test-v1': {
              'name': 'Gemini Test',
              'modalities': {'input': ['text', 'image', 'video'], 'output': ['text']},
              'limit': {'context': 1000000, 'output': 64000},
            },
          },
        },
      },
    });
    AiRegistryCache.reader = () => feed;
    AiRegistryCache.writer = (_) {};
    addTearDown(() {
      AiRegistryCache.reader = null;
      AiRegistryCache.writer = null;
      resetCatalog();
    });
    await warmCatalog();
    final meta = enrich(emptyModel('gemini-test-v1'), 'google');
    expect(meta.vision, isTrue);
    expect(meta.video, isTrue);
    expect(meta.contextWindow, 1000000);
  });

  test('the runtime gate fills video from the catalog even when the stored entry is stale', () {
    // a provider fetched before the catalog learned about video keeps the old
    // flags on disk; capsOf must not trust that stale copy or deepseek v4.1
    // flash keeps refusing clips the official API accepts
    resetCatalog();
    final s = _settings([
      _m('deepseek-flash'),
    ], [
      ChainNode(id: 'n', providerId: 'p1', modelId: 'deepseek-flash'),
    ]);
    final caps = chainCaps(s, s.chain);
    expect(caps.vision, isTrue);
    expect(caps.video, isTrue);
  });

  test('the feed cannot strip video from deepseek v4.1 flash', () async {
    // models.dev lists deepseek-flash as text+image only, but the official
    // API takes native video: the registry must not let the feed block a
    // capability the provider ships
    final feed = jsonEncode({
      'v': 2,
      'at': DateTime.now().millisecondsSinceEpoch,
      'data': {
        'deepseek': {
          'name': 'DeepSeek',
          'models': {
            'deepseek-flash': {
              'name': 'DeepSeek V4.1 Flash',
              'modalities': {'input': ['text', 'image'], 'output': ['text']},
              'limit': {'context': 1000000, 'output': 393216},
            },
          },
        },
      },
    });
    AiRegistryCache.reader = () => feed;
    AiRegistryCache.writer = (_) {};
    addTearDown(() {
      AiRegistryCache.reader = null;
      AiRegistryCache.writer = null;
      resetCatalog();
    });
    await warmCatalog();
    final flash = enrich(emptyModel('deepseek-flash'), 'deepseek');
    expect(flash.vision, isTrue);
    expect(flash.video, isTrue, reason: 'deepseek v4.1 flash takes native video input');
    final viaRouter = enrich(emptyModel('deepseek/deepseek-v4.1-flash'), 'openrouter');
    expect(viaRouter.video, isTrue);
  });

  group('model list reachability', () {
    const key = 'private-active-key';
    const otherKey = 'private-retired-key';
    final cached = [emptyModel('cached').copyWith(source: ModelSource.api)];
    Provider provider({String? modelsPath}) => Provider.defaults(
      id: 'fixture', name: 'Fixture', baseUrl: 'https://relay.example/v1?tenant=oak', modelsPath: modelsPath,
      models: cached,
    )..modelsSource = ModelSource.api;

    test('the legacy result constructor still accepts API and catalog results', () {
      const api = ModelListResult(models: [], source: ModelSource.api, fetchedAt: 0, warning: 'legacy');
      const catalog = ModelListResult(models: [], source: ModelSource.catalog, fetchedAt: 0);
      expect(api.ok, isTrue);
      expect(api.error, isNull);
      expect(catalog.ok, isFalse);
    });

    test('HTTP failure is connected but cached API models are not a successful fetch', () async {
      final response = jsonEncode({'error': {'message': '$otherKey ${'a' * 370} $key'}});
      final result = await http.runWithClient(
        () => fetchProviderModels(provider(), key, secrets: [otherKey]),
        () => MockClient((_) async => http.Response(response, 429, headers: {'retry-after': '2'})),
      );
      expect(result.connected, isTrue);
      expect(result.ok, isFalse);
      expect(result.models, cached);
      expect(result.source, ModelSource.api);
      expect(result.error?.kind, AiErrorKind.rate);
      expect(result.error?.status, 429);
      expect(result.error?.retryAfter, const Duration(seconds: 2));
      expect(result.warning, allOf(contains('[redacted]'), isNot(contains('private-'))));
    });

    test('empty and invalid JSON replies both count as HTTP responses', () async {
      for (final entry in const {'{"data":[]}': AiErrorKind.empty, 'not JSON': AiErrorKind.server}.entries) {
        final result = await http.runWithClient(
          () => fetchProviderModels(provider(), key),
          () => MockClient((_) async => http.Response(entry.key, 200)),
        );
        expect(result.connected, isTrue);
        expect(result.ok, isFalse);
        expect(result.models, cached);
        expect(result.error?.kind, entry.value);
      }
    });

    test('no endpoint, no key or a pre-cancelled request never sends HTTP', () async {
      var requestCount = 0;
      await http.runWithClient(() async {
        final results = [
          await fetchProviderModels(provider(modelsPath: ''), key),
          await fetchProviderModels(provider(), ''),
          await fetchProviderModels(provider(), key, cancel: AiCancel()..cancel()),
        ];
        expect(results.map((result) => result.connected), [false, false, false]);
        expect(results.map((result) => result.ok), [false, false, false]);
        expect(results.last.error?.kind, AiErrorKind.aborted);
      }, () => MockClient((_) async {
        requestCount++;
        return http.Response('{"data":[]}', 200);
      }));
      expect(requestCount, 0);
    });

    test('a configured Anthropic list uses version and auth headers and refreshes the cache', () async {
      resetCatalog();
      AiRegistryCache.reader = () => jsonEncode({
        'v': 2, 'at': DateTime.now().millisecondsSinceEpoch,
        'data': {'fixture': {'name': 'Fixture', 'models': {}}},
      });
      AiRegistryCache.writer = (_) {};
      addTearDown(() {
        AiRegistryCache.reader = null;
        AiRegistryCache.writer = null;
        resetCatalog();
      });

      final anthropic = provider()
        ..kind = ProviderKind.anthropic
        ..authStyle = AuthStyle.xApiKey;
      final result = await http.runWithClient(
        () => fetchProviderModels(anthropic, key),
        () => MockClient((request) async {
          expect(request.url.toString(), 'https://relay.example/v1/models?tenant=oak');
          expect(request.headers['anthropic-version'], '2023-06-01');
          expect(request.headers['x-api-key'], key);
          return http.Response('{"data":[{"id":"new-model","display_name":"New Model"}]}', 200);
        }),
      );
      expect(result.connected, isTrue);
      expect(result.ok, isTrue);
      expect(result.models.single.id, 'new-model');
      expect(result.error, isNull);
    });
  });
}

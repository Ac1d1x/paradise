import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart' show TextPart;
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/executor.dart';
import 'package:paradise/data/ai/pool_router.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/image_gen_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Scripted implements ProtocolClient {
  _Scripted(this.behave);

  /// Called with (key secret, call number for that key).
  final Stream<StreamChunk> Function(String key, int n) behave;
  final order = <String>[];
  final calls = <String, int>{};

  @override
  Stream<StreamChunk> stream(ModelRequest req) {
    final key = req.key.secret;
    order.add('${req.modelId}:$key');
    final n = calls[key] = (calls[key] ?? 0) + 1;
    return behave(key, n);
  }
}

Stream<StreamChunk> _ok(String text) => Stream.value(StreamChunk.text(text));

Stream<StreamChunk> _fail(AiErrorKind kind, [int status = 0]) =>
    Stream<StreamChunk>.error(AiError(kind, kind.name, status));

const _msgs = [
  ChatTurn('user', [TextPart('hi')])
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AiConfig config;
  late Provider provider;
  late List<ApiKeyEntry> keys;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    config = await AiConfig.load();
    addTearDown(config.dispose);
    addTearDown(() => protocolOverride = null);
    config.addProvider(Provider(
      id: 'p',
      name: 'P',
      baseUrl: 'https://example.test/v1',
      models: const [ModelEntry(id: 'm')],
    ));
    for (final k in ['k1', 'k2', 'k3']) {
      config.addKey('p', label: k, secret: k);
    }
    provider = config.providerOf('p')!;
    keys = config.usableKeys('p');
  });

  Future<ExecutionResult> run(
    _Scripted fake, {
    required RetryPolicy retry,
    Future<List<ChatTurn>?> Function()? onCompact,
    void Function(StreamChunk)? onChunk,
  }) {
    protocolOverride = (_) => fake;
    return executeTarget(
      target: ExecutionTarget(provider: provider, modelId: 'm', keys: keys),
      system: '',
      messages: _msgs,
      settings: config.settings,
      retry: retry,
      onChunk: onChunk ?? (_) {},
      onCompact: onCompact,
    );
  }

  const fast = RetryPolicy(maxRetries: 2, retryIntervalMs: 0);

  group('multi-key HTTP retry', () {
    test('a failing key falls through to the next one in the same round',
        () async {
      final fake = _Scripted((key, _) => switch (key) {
            'k1' => _fail(AiErrorKind.rate, 429),
            'k2' => _fail(AiErrorKind.server, 503),
            _ => _ok('done'),
          });
      final res = await run(fake, retry: fast);
      expect(res.ok, isTrue);
      expect(res.text, 'done');
      expect(fake.order, ['m:k1', 'm:k2', 'm:k3']);
      expect(res.attempts.every((a) => a.round == 1), isTrue);
    });

    test('after every key fails the next round restarts from the first key',
        () async {
      final fake = _Scripted((key, n) =>
          n == 1 ? _fail(AiErrorKind.server, 500) : _ok('recovered'));
      final res = await run(fake, retry: fast);
      expect(res.ok, isTrue);
      expect(fake.order, ['m:k1', 'm:k2', 'm:k3', 'm:k1']);
      expect(res.attempts.last.round, 2);
    });

    test('the number of rounds is bounded by maxRetries', () async {
      final fake = _Scripted((_, __) => _fail(AiErrorKind.server, 500));
      final res = await run(
        fake,
        retry: const RetryPolicy(maxRetries: 1, retryIntervalMs: 0),
      );
      expect(res.ok, isFalse);
      expect(res.error?.kind, AiErrorKind.server);
      expect(fake.order, hasLength(6), reason: '2 rounds x 3 keys');
    });

    test('the retry interval is honoured between rounds', () async {
      final fake = _Scripted(
          (key, n) => n == 1 ? _fail(AiErrorKind.network) : _ok('late'));
      final clock = Stopwatch()..start();
      final res = await run(
        fake,
        retry: const RetryPolicy(maxRetries: 1, retryIntervalMs: 200),
      );
      expect(res.ok, isTrue);
      expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(190));
    });

    test('Retry-After extends the inter-round wait when respected', () async {
      final fake = _Scripted((key, n) => n == 1
          ? Stream<StreamChunk>.error(const AiError(
              AiErrorKind.rate, 'slow down', 429, Duration(milliseconds: 220)))
          : _ok('after'));
      final clock = Stopwatch()..start();
      final res = await run(
        fake,
        retry: const RetryPolicy(
          maxRetries: 1,
          retryIntervalMs: 10,
          respectRetryAfter: true,
        ),
      );
      expect(res.ok, isTrue);
      expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(200));
    });

    test('auth failures on every key do not wait or restart', () async {
      final fake = _Scripted((_, __) => _fail(AiErrorKind.auth, 401));
      final res = await run(fake, retry: fast);
      expect(res.error?.kind, AiErrorKind.auth);
      expect(fake.order, ['m:k1', 'm:k2', 'm:k3']);
    });

    test('a malformed request stops at once, other keys cannot fix it',
        () async {
      final fake = _Scripted((_, __) => _fail(AiErrorKind.badRequest, 400));
      final res = await run(fake, retry: fast);
      expect(res.error?.kind, AiErrorKind.badRequest);
      expect(fake.order, ['m:k1']);
    });

    test('a failure after visible output is never retried', () async {
      Stream<StreamChunk> dropping() async* {
        yield const StreamChunk.text('half');
        throw const AiError(AiErrorKind.network, 'dropped');
      }

      final fake = _Scripted((key, _) => dropping());
      final seen = <String>[];
      final res =
          await run(fake, retry: fast, onChunk: (c) => seen.add(c.delta));
      expect(res.ok, isFalse);
      expect(res.emittedOutput, isTrue);
      expect(res.text, 'half');
      expect(seen, ['half']);
      expect(fake.order, ['m:k1']);
    });

    test('reasoning output also prevents another attempt from taking over',
        () async {
      Stream<StreamChunk> thinkingThenFail() async* {
        yield const StreamChunk.reasoning('planning');
        throw const AiError(AiErrorKind.network, 'dropped');
      }

      final fake = _Scripted((_, __) => thinkingThenFail());
      final res = await run(fake, retry: fast);

      expect(res.ok, isFalse);
      expect(res.emittedOutput, isTrue);
      expect(fake.order, ['m:k1']);
    });

    test('an empty stream counts as a retryable failure', () async {
      final fake = _Scripted((key, n) =>
          key == 'k1' ? const Stream<StreamChunk>.empty() : _ok('ok'));
      final res = await run(fake, retry: fast);
      expect(res.text, 'ok');
      expect(fake.order, ['m:k1', 'm:k2']);
    });

    test('failed compaction does not replay the overflowing request', () async {
      final fake =
          _Scripted((key, n) => _fail(AiErrorKind.contextOverflow, 400));
      final res = await run(fake, retry: fast, onCompact: () async => null);
      expect(res.error?.isOverflow, isTrue);
      expect(fake.order, ['m:k1']);
    });

    test('context overflow compacts once and reuses the same key', () async {
      var compacted = 0;
      final fake = _Scripted((key, n) =>
          n == 1 ? _fail(AiErrorKind.contextOverflow, 400) : _ok('fit'));
      final res = await run(fake, retry: fast, onCompact: () async {
        compacted++;
        return const [
          ChatTurn('user', [TextPart('short')])
        ];
      });
      expect(res.text, 'fit');
      expect(compacted, 1);
      expect(fake.order, ['m:k1', 'm:k1']);
    });

    test('a cancelled run stops before the next key', () async {
      final cancel = AiCancel();
      final fake = _Scripted((key, _) {
        cancel.cancel();
        return _fail(AiErrorKind.server, 500);
      });
      protocolOverride = (_) => fake;
      final res = await executeTarget(
        target: ExecutionTarget(provider: provider, modelId: 'm', keys: keys),
        system: '',
        messages: _msgs,
        settings: config.settings,
        retry: fast,
        onChunk: (_) {},
        cancel: cancel,
      );
      expect(res.error?.kind, AiErrorKind.aborted);
      expect(fake.order, ['m:k1']);
    });

    test('disabled keys are skipped', () async {
      config.patchKey('p', keys[0].id, enabled: false);
      keys = config.usableKeys('p');
      final fake = _Scripted((_, __) => _ok('ok'));
      await run(fake, retry: fast);
      expect(fake.order, ['m:k2']);
    });
  });

  group('sticky weighted pool', () {
    late PoolEntry a;
    late PoolEntry b;

    setUp(() {
      config.addProvider(Provider(
        id: 'q',
        name: 'Q',
        baseUrl: 'https://q.test/v1',
        models: const [ModelEntry(id: 'qm')],
      ));
      config.saveApiKey('q', 'qk');
      a = config.addPoolEntry('p', 'm', weight: 1)!;
      b = config.addPoolEntry('q', 'qm', weight: 19)!;
      config.update(
        (s) => s.copyWith(
          retry: const RetryPolicy(maxRetries: 0, retryIntervalMs: 0),
        ),
      );
    });

    List<String> order(StickyPoolRouter r, {String? session}) => r
        .orderTargets(
          settings: config.settings,
          keysOf: config.usableKeys,
          sessionId: session,
        )
        .map((t) => t.modelId)
        .toList();

    test('a failed key stays behind a healthy one across requests', () async {
      final fake = _Scripted(
          (key, n) => key == 'k1' ? _fail(AiErrorKind.auth, 401) : _ok('ok'));
      protocolOverride = (_) => fake;
      for (var i = 0; i < 2; i++) {
        await config.gateway.runDirect(
            provider: provider, modelId: 'm', messages: _msgs, system: '');
      }
      expect(fake.calls['k1'], 1);
    });

    test('unreachable nodes yield to healthy fallbacks across sessions',
        () async {
      final fake = _Scripted(
          (key, n) => key == 'qk' ? _ok('ok') : _fail(AiErrorKind.timeout));
      protocolOverride = (_) => fake;
      for (var i = 0; i < 2; i++) {
        await config.gateway.runPooled(
            system: '',
            messages: _msgs,
            onChunk: (_) {},
            overrideModelId: 'm',
            overrideProviderId: 'p');
      }
      expect(fake.calls['k1'], 1);
    });

    test('key and node cooldowns expire independently and success clears them',
        () {
      var now = DateTime.utc(2026);
      final health = RouteHealth(now: () => now);
      final target =
          ExecutionTarget(provider: provider, modelId: 'm', keys: keys);
      health.record(
          target, keys.first, const AiError(AiErrorKind.auth, 'expired', 401));
      health.record(
          target, keys.last, const AiError(AiErrorKind.timeout, 'offline'));
      expect(health.cold(target), isTrue);
      now = now.add(const Duration(seconds: 20));
      expect(health.cold(target), isFalse);
      expect(health.order(target, keys).last, keys.first);
      now = now.add(const Duration(seconds: 100));
      expect(health.order(target, keys), keys);
      health.record(
          target, keys.first, const AiError(AiErrorKind.rate, 'busy', 429));
      expect(health.order(target, keys).last, keys.first);
      health.record(target, keys.first, null);
      expect(health.order(target, keys), keys);
    });

    test('weights decide how often an entry leads a new session', () {
      final router = StickyPoolRouter(random: math.Random(7));
      var heavy = 0;
      for (var i = 0; i < 400; i++) {
        if (order(router).first == 'qm') heavy++;
      }
      expect(heavy, greaterThan(340));
      expect(heavy, lessThan(400),
          reason: 'the light entry is still reachable');
    });

    test('a session sticks to its bound entry ahead of the weights', () {
      final router = StickyPoolRouter(random: math.Random(1));
      router.bind('chat', a.id);
      for (var i = 0; i < 50; i++) {
        expect(order(router, session: 'chat').first, 'm');
      }
      config.update((s) => s.copyWith(stickyRouting: false));
      var leadsA = 0;
      for (var i = 0; i < 100; i++) {
        if (order(router, session: 'chat').first == 'm') leadsA++;
      }
      expect(leadsA, lessThan(20), reason: 'sticky off follows the weights');
    });

    test('every enabled entry is tried once and disabled ones never are', () {
      config.patchPoolEntry(a.id, enabled: false);
      expect(order(StickyPoolRouter()), ['qm']);
      config.patchPoolEntry(a.id, enabled: true);
      expect(order(StickyPoolRouter()).toSet(), {'m', 'qm'});
    });

    test('the gateway breaks the stickiness when the bound entry dies',
        () async {
      final fake = _Scripted((key, _) =>
          key == 'qk' ? _ok('from q') : _fail(AiErrorKind.server, 500));
      protocolOverride = (_) => fake;
      final gateway = config.gateway;
      gateway.router.bind('chat', a.id);

      final first = await gateway.runPooled(
        system: '',
        messages: _msgs,
        onChunk: (_) {},
        sessionId: 'chat',
      );
      expect(first.text, 'from q');
      expect(fake.order.first, startsWith('m:'));
      expect(gateway.stickyEntryOf('chat'), b.id,
          reason: 'the session is now bound to the entry that answered');

      fake.order.clear();
      final second = await gateway.runPooled(
        system: '',
        messages: _msgs,
        onChunk: (_) {},
        sessionId: 'chat',
      );
      expect(second.text, 'from q');
      expect(fake.order, ['qm:qk'], reason: 'sticky goes straight to q');
    });

    test('removing a pool entry prunes sessions bound to it', () {
      config.gateway.router.bind('chat', a.id);
      config.removePoolEntry(a.id);
      expect(config.gateway.stickyEntryOf('chat'), isNull);
    });
  });

  group('gateway settings', () {
    test('settings survive a json round trip', () {
      config.addPoolEntry('p', 'm',
          weight: 42, params: const ModelParams(temperature: 0.4));
      config.update((s) => s.copyWith(
            retry: const RetryPolicy(maxRetries: 4, retryIntervalMs: 2500),
            stickyRouting: false,
            globalHeaders: const {'X-Team': 'a'},
          ));
      final back = AiGatewaySettings.fromJson(config.settings.toJson());
      expect(back.pool.single.weight, 42);
      expect(back.pool.single.params.temperature, 0.4);
      expect(back.retry.maxRetries, 4);
      expect(back.retry.retryIntervalMs, 2500);
      expect(back.stickyRouting, isFalse);
      expect(back.globalHeaders, {'X-Team': 'a'});
      expect(back.providers.map((p) => p.id),
          config.settings.providers.map((p) => p.id));
    });

    test('pool entries pointing at unknown providers are dropped on load', () {
      final doc = config.settings.toJson();
      (doc['pool'] as List).add({
        'id': 'x',
        'providerId': 'ghost',
        'modelId': 'm',
        'weight': 5,
      });
      expect(AiGatewaySettings.fromJson(doc).pool, isEmpty);
    });

    test('the free relay is always present and keyless until enabled', () {
      expect(config.providerOf(relayProviderId), isNotNull);
      expect(config.relayEnabled, isFalse);
    });

    test('bulk key import skips blanks and duplicates', () {
      final added = config.importKeys('p', 'k1\n\nnew-a, new-b\nnew-a');
      expect(added, 2);
      expect(config.keysOf('p').map((k) => k.secret),
          ['k1', 'k2', 'k3', 'new-a', 'new-b']);
    });

    test('keys keep their order and can be reordered', () {
      final id = config.keysOf('p').last.id;
      config.moveKey('p', id, -2);
      expect(config.keysOf('p').map((k) => k.secret), ['k3', 'k1', 'k2']);
    });

    test('ImageGenConfig persists independently and merges cleanly', () async {
      final sp = await SharedPreferences.getInstance();
      final img = ImageGenConfig.fromPrefs(sp);
      img.setTarget(providerId: 'p', modelId: 'gpt-image-1');
      img.setSize('1536x1024');
      final reloaded = ImageGenConfig.fromPrefs(sp);
      expect(reloaded.providerId, 'p');
      expect(reloaded.modelId, 'gpt-image-1');
      expect(reloaded.size, '1536x1024');
      expect(reloaded.importBackup(reloaded.toJson(), merge: true), isFalse);
    });
  });
}

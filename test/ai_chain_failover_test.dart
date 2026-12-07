import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/adapters.dart';
import 'package:paradise/data/ai/chain.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/health.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/request_log.dart';
import 'package:paradise/data/ai/router.dart';

const _primary = ChainNode(id: 'primary', providerId: 'main', modelId: 'primary', retries: 1);
const _backup = ChainNode(id: 'fallback', providerId: 'backup', modelId: 'fallback');
const _first = ResolvedKey(id: 'first', label: 'First key', secret: 'primary-secret');
const _second = ResolvedKey(id: 'second', label: 'Second key', secret: 'secondary-secret');
const _backupKey = ResolvedKey(id: 'spare', label: 'Backup key', secret: 'backup-secret');
const _success = StreamChunk.text('answer');
const _network = AiError(AiErrorKind.network, 'connection lost');
const _immediate = RetryPolicy(backoffMs: [], jitter: false);

class _Adapter implements ProviderAdapter {
  _Adapter(this.respond);

  final Stream<StreamChunk> Function(StreamRequest request) respond;
  final requests = <StreamRequest>[];

  @override
  Stream<StreamChunk> stream(StreamRequest request) {
    requests.add(request);
    return respond(request);
  }
}

void main() {
  late DateTime now;
  late HealthBook health;
  late RequestLog log;
  late AiSettings settings;
  late Map<String, List<ResolvedKey>> keys;
  final events = <ChainEvent>[];

  setUp(() {
    now = DateTime.utc(2026, 12, 8);
    health = HealthBook(now: () => now);
    log = RequestLog();
    settings = AiSettings(
      providers: [Provider.defaults(id: 'main', name: 'Main'), Provider.defaults(id: 'backup', name: 'Backup')],
      chain: const [_primary, _backup], replyMode: ReplyMode.full, temperature: 1, maxOutput: 0,
      firstBubbleDelayMs: 0, bubbleGapScale: 1, pacingJitter: 0, stripMarkdownInCharacterMode: false,
      compaction: const CompactionSettings(),
    );
    keys = {'main': const [_first], 'backup': const [_backupKey]};
    events.clear();
  });
  tearDown(() {
    adapterOverride = null;
    health.dispose();
    log.dispose();
  });

  _Adapter install(Stream<StreamChunk> Function(StreamRequest) respond) {
    final adapter = _Adapter(respond);
    adapterOverride = (_) => adapter;
    return adapter;
  }

  Future<ChainOutcome> run({List<ResolvedTarget>? targets, AiCancel? cancel, bool bypassCooldown = false,
      Future<void> Function()? onCompact, List<ChatTurn> messages = const [], RetryPolicy policy = _immediate,
      void Function(StreamChunk)? onChunk}) => runChain(
    targets: targets ?? Router(health).plan(settings: settings, keysOf: (id) => keys[id] ?? []).targets,
    system: '', messages: messages, settings: settings, health: health, log: log, bypassCooldown: bypassCooldown,
    options: ChainOptions(onChunk: onChunk ?? (_) {}, retryPolicy: policy, onEvent: events.add, cancel: cancel, onCompact: onCompact),
  );

  test('auth rotates immediately and leaves the replacement key its retry budget', () async {
    keys['main'] = const [_first, _second];
    var secondCalls = 0;
    final adapter = install((request) async* {
      if (request.key == _first) throw const AiError(AiErrorKind.auth, 'Bearer primary-secret', 401);
      if (++secondCalls == 1) throw _network;
      yield _success;
    });
    final outcome = await run();

    expect(outcome.error, isNull);
    expect(outcome.servedBy, _primary);
    expect(adapter.requests.map((request) => request.key.id), ['first', 'second', 'second']);
    expect(outcome.attemptDetails.map((report) => report.attempts), [1, 2, 3]);
    expect(outcome.attemptDetails.first.error?.message, 'Bearer [redacted]');
    final rotated = events.singleWhere((event) => event.kind == ChainEventKind.keyRotated);
    expect(rotated.keyLabel, _second.label);
    expect(rotated.message, isNull);
    expect(health.keyCooling('main', 'first'), const Duration(minutes: 30));
    expect(health.keyStatusOf('main', 'second').state, HealthState.ok);
    expect(log.entries.map((entry) => entry.outcome), ['ok', 'error', 'error']);
    expect(log.export(), isNot(contains(_first.secret)));
  });

  test('rate limit rotates immediately, ignoring a long Retry-After on the old key', () async {
    keys['main'] = const [_first, _second];
    final adapter = install((request) async* {
      if (request.key == _first) throw const AiError(AiErrorKind.rate, 'slow down', 429, Duration(seconds: 5));
      yield _success;
    });
    final outcome = await run().timeout(const Duration(seconds: 2));
    expect(outcome.servedBy, _primary);
    expect(adapter.requests.map((request) => request.key.id), ['first', 'second']);
    expect(health.keyCooling('main', 'first'), const Duration(seconds: 5));
  });

  test('rate limit without a short Retry-After skips to the next node', () async {
    for (final delay in [null, const Duration(seconds: 6)]) {
      health.reset();
      final adapter = install((request) async* {
        if (request.model == _primary.modelId) throw AiError(AiErrorKind.rate, 'slow down', 429, delay);
        yield _success;
      });
      final outcome = await run();
      expect(outcome.servedBy, _backup);
      expect(adapter.requests.map((request) => request.model), ['primary', 'fallback']);
    }
  });

  test('healthy requests rotate their starting key without waiting for a failure', () async {
    keys['main'] = const [_first, _second];
    final adapter = install((_) => Stream.value(_success));
    await run();
    await run();
    await run();
    expect(adapter.requests.map((request) => request.key.id), ['first', 'second', 'first']);
  });

  test('consecutive target failures move the backup to the front on the next message', () async {
    final adapter = install((request) async* {
      if (request.model == _primary.modelId) throw _network;
      yield _success;
    });
    expect((await run()).servedBy, _backup);
    expect(health.targetCooling('main', 'primary'), const Duration(seconds: 20));
    expect((await run()).servedBy, _backup);
    expect(adapter.requests.map((request) => request.model), ['primary', 'primary', 'fallback', 'fallback']);
  });

  test('one failed half-open target probe resumes cooling and does not use its retry budget', () async {
    for (var failure = 0; failure < 2; failure++) {
      health.onFailure(providerId: 'main', keyId: 'first', modelId: 'primary', error: _network);
    }
    now = now.add(const Duration(seconds: 20));
    final adapter = install((request) async* {
      if (request.model == _primary.modelId) throw _network;
      yield _success;
    });
    expect((await run()).servedBy, _backup);
    expect(health.targetCooling('main', 'primary'), const Duration(seconds: 40));
    expect(adapter.requests.map((request) => request.model), ['primary', 'fallback']);
  });

  test('a second half-open request skips the busy target with an informative event', () async {
    for (var failure = 0; failure < 2; failure++) {
      health.onFailure(providerId: 'main', keyId: 'first', modelId: 'primary', error: _network);
    }
    now = now.add(const Duration(seconds: 20));
    final started = Completer<void>();
    final release = Completer<void>();
    final adapter = install((request) async* {
      if (request.model == _primary.modelId) {
        started.complete();
        await release.future;
      }
      yield _success;
    });
    final probing = run();
    await started.future;
    try {
      expect((await run()).servedBy, _backup);
      final skipped = events.singleWhere((event) => event.kind == ChainEventKind.skipped);
      expect(skipped.node, _primary);
      expect(skipped.skipReason, SkipReason.cooling);
      expect(skipped.probeInFlight, isTrue);
      expect(skipped.message, isNotEmpty);
    } finally {
      release.complete();
      expect((await probing).servedBy, _primary);
    }
    expect(adapter.requests.map((request) => request.model), ['primary', 'fallback']);
  });

  test('target cooling never prevents the last available route from being tried', () async {
    settings = settings.copyWith(chain: const [_primary]);
    for (var failure = 0; failure < 2; failure++) {
      health.onFailure(providerId: 'main', keyId: 'first', modelId: 'primary', error: _network);
    }
    final adapter = install((_) => Stream.value(_success));
    expect((await run()).servedBy, _primary);
    expect(adapter.requests.length, 1);
    expect(health.targetCooling('main', 'primary'), isNull);
  });

  test('explicit probe bypass and the global toggle still record health', () async {
    final direct = Router(health).plan(settings: settings, nodes: const [_primary], keysOf: (_) => const [_first]).targets;
    health.onFailure(providerId: 'main', keyId: 'first', modelId: 'primary', error: const AiError(AiErrorKind.auth, 'invalid'));
    final adapter = install((_) => Stream.value(_success));
    expect((await run(targets: direct, bypassCooldown: true)).servedBy, _primary);
    expect(health.keyStatusOf('main', 'first').state, HealthState.ok);
    health.onFailure(providerId: 'main', keyId: 'first', modelId: 'primary', error: const AiError(AiErrorKind.quota, 'balance'));
    settings = settings.copyWith(cooldownEnabled: false, requestLogEnabled: false);
    expect((await run()).servedBy, _primary);
    expect(health.keyStatusOf('main', 'first').state, HealthState.ok);
    expect(adapter.requests.length, 2);
    expect(log.entries.length, 1);
  });

  for (final kind in [AiErrorKind.badRequest, AiErrorKind.notFound, AiErrorKind.unknown]) {
    test('${kind.name} with a 4xx status neither retries nor updates health', () async {
      keys['main'] = const [_first, _second];
      final adapter = install((request) async* {
        if (request.model == _primary.modelId) throw AiError(kind, 'request rejected', 499);
        yield _success;
      });
      final outcome = await run();
      expect(adapter.requests.map((request) => request.model), ['primary', 'fallback']);
      expect(outcome.attemptDetails.first.error?.kind, kind);
      expect(health.statusOf('main', 'primary').lastError, isNull);
      expect(health.keyStatusOf('main', 'first').lastError, isNull);
    });
  }

  test('a visible tool call survives a partial failure and prevents failover', () async {
    const tool = ToolCallPart(id: 'call', name: 'lookup', args: {});
    final adapter = install((_) async* {
      yield const StreamChunk.tool(tool);
      yield const StreamChunk.text('partial');
      throw _network;
    });
    final outcome = await run();
    expect(adapter.requests.length, 1);
    expect(outcome.text, 'partial');
    expect(outcome.toolCalls, [tool]);
    expect(outcome.error?.kind, AiErrorKind.network);
    expect(outcome.servedBy, _primary);
  });

  test('the 12-attempt cap is shared by all keys and nodes', () async {
    final manyKeys = List.generate(12, (index) => ResolvedKey(id: 'key-$index', label: 'Key $index', secret: 'secret-$index'));
    keys['main'] = manyKeys;
    var refused = 0;
    final adapter = install((request) async* {
      if (request.model == 'middle') throw _network;
      if (refused++ < 10) throw const AiError(AiErrorKind.quota, 'balance');
      yield _success;
    });
    settings = settings.copyWith(chain: [_primary.copyWith(retries: 0), const ChainNode(id: 'middle', providerId: 'backup', modelId: 'middle', retries: 5), _backup]);
    keys['main'] = manyKeys.take(10).toList();
    final outcome = await run();
    expect(outcome.attemptDetails.length, 12);
    expect(adapter.requests.map((request) => request.model), [...List.filled(10, 'primary'), 'middle', 'middle']);
    expect(log.entries.length, 12);
    expect(outcome.error?.kind, AiErrorKind.network);
  });

  test('compaction rebuilds the request from the updated messages', () async {
    final messages = [const ChatTurn('user', [TextPart('long history')])];
    final received = <String>[];
    final adapter = install((request) async* {
      final text = (request.messages.single.content.single as TextPart).text;
      received.add(text);
      if (text == 'long history') throw const AiError(AiErrorKind.contextOverflow, 'too long');
      yield _success;
    });
    final outcome = await run(messages: messages, onCompact: () async {
      messages[0] = const ChatTurn('user', [TextPart('condensed')]);
    });
    expect(received, ['long history', 'condensed']);
    expect(adapter.requests.first, isNot(same(adapter.requests.last)));
    expect(outcome.attemptDetails.first.error?.kind, AiErrorKind.contextOverflow);
    expect(outcome.text, 'answer');
  });

  test('stop wakes backoff without inventing a network attempt or a health failure', () async {
    final cancel = AiCancel();
    late Timer stopTimer;
    log.addListener(() => stopTimer = Timer(const Duration(milliseconds: 5), cancel.cancel));
    final adapter = install((_) => Stream.error(_network));
    final outcome = await run(cancel: cancel, policy: const RetryPolicy(backoffMs: [30000], jitter: false))
      .timeout(const Duration(seconds: 2));
    expect(stopTimer.isActive, isFalse);
    expect(outcome.error?.kind, AiErrorKind.aborted);
    expect(adapter.requests.length, 1);
    expect(outcome.attemptDetails.single.error?.kind, AiErrorKind.network);
    expect(health.targetCooling('main', 'primary'), isNull);
    expect(log.entries.length, 1);
  });
}

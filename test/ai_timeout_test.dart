import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/adapters.dart';
import 'package:paradise/data/ai/chain.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/health.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/router.dart';
import 'package:paradise/data/ai/sse.dart';

class _Client extends http.BaseClient {
  final response = Completer<http.StreamedResponse>();
  void Function()? onClose;
  int closes = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => response.future;

  @override
  void close() {
    closes++;
    onClose?.call();
  }
}

class _SseAdapter implements ProviderAdapter {
  _SseAdapter() {
    body = StreamController<List<int>>.broadcast(onListen: listening.complete);
  }

  final client = _Client();
  final listening = Completer<void>();
  late final StreamController<List<int>> body;

  void send(String raw) => body.add(utf8.encode(raw));

  @override
  Stream<StreamChunk> stream(StreamRequest request) async* {
    final net = request.net;
    final live = Live(client, http.StreamedResponse(body.stream, 200));
    await for (final event in readSse(live, firstEvent: Duration(milliseconds: net.firstEventMs),
      idle: Duration(milliseconds: net.idleMs), total: Duration(milliseconds: net.totalMs), cancel: request.cancel)) {
      final data = jsonDecode(event.data) as Map<String, dynamic>;
      if (data['reasoning'] case final String text) yield StreamChunk.reasoning(text);
      if (data['text'] case final String text) yield StreamChunk.text(text);
    }
  }
}

void main() {
  late _SseAdapter adapter;
  late HealthBook health;
  const node = ChainNode(id: 'node', providerId: 'provider', modelId: 'model');
  const key = ResolvedKey(id: 'primary', label: 'Primary', secret: 'timeout-fixture-key');

  setUp(() {
    adapter = _SseAdapter();
    adapterOverride = (_) => adapter;
    health = HealthBook();
  });
  tearDown(() async {
    adapterOverride = null;
    await adapter.body.close();
    health.dispose();
  });

  Future<ChainOutcome> run(NetPolicy net, {AiCancel? cancel, void Function(StreamChunk)? onChunk}) {
    final settings = AiSettings(providers: [Provider.defaults(id: 'provider', name: 'Provider')], chain: const [node],
      replyMode: ReplyMode.full, temperature: 1, maxOutput: 0, firstBubbleDelayMs: 0, bubbleGapScale: 1,
      pacingJitter: 0, stripMarkdownInCharacterMode: false, compaction: const CompactionSettings(), net: net);
    return runChain(targets: Router(health).plan(settings: settings, keysOf: (_) => const [key]).targets,
      system: '', messages: const [], settings: settings, health: health, options: ChainOptions(onChunk: onChunk ?? (_) {}, cancel: cancel))
      .timeout(const Duration(seconds: 3));
  }

  test('postJson connection timeout closes its client', () async {
    final client = _Client();
    await expectLater(postJson('https://fixture.invalid/v1', headers: {}, body: {}, client: client, timeout: const Duration(milliseconds: 30)),
      throwsA(isA<AiError>().having((error) => error.kind, 'kind', AiErrorKind.timeout)));
    expect(client.closes, 1);
  });

  test('first-event timeout ignores comment frames and partial bytes', () async {
    final pending = run(const NetPolicy(firstEventMs: 100));
    await adapter.listening.future;
    adapter.send(': keepalive\n\n');
    adapter.send('data: {"text":');
    final outcome = await pending;
    expect(outcome.error?.kind, AiErrorKind.timeout);
    expect(outcome.error?.message, 'SSE first event timeout');
    expect(outcome.attemptDetails.single.ttftMs, isNull);
    expect(adapter.client.closes, 1);
  });

  test('idle timeout after text leaves that partial and closes the client', () async {
    final pending = run(const NetPolicy(firstEventMs: 500, idleMs: 65));
    await adapter.listening.future;
    adapter.send('data: {"text":"partial"}\n\n');
    final outcome = await pending;
    expect(outcome.error?.kind, AiErrorKind.timeout);
    expect(outcome.error?.message, 'SSE idle timeout');
    expect(outcome.text, 'partial');
    expect(outcome.servedBy, node);
    expect(outcome.attemptDetails.single.ttftMs, isNonNegative);
    expect(adapter.client.closes, 1);
  });

  test('reasoning events keep SSE alive until visible text arrives', () async {
    final seen = <StreamChunk>[];
    final pending = run(const NetPolicy(firstEventMs: 500, idleMs: 160), onChunk: seen.add);
    await adapter.listening.future;
    adapter.send('data: {"reasoning":"a"}\n\n');
    final schedule = [
      Timer(const Duration(milliseconds: 70), () => adapter.send('data: {"reasoning":"b"}\n\n')),
      Timer(const Duration(milliseconds: 140), () => adapter.send('data: {"reasoning":"c"}\n\n')),
      Timer(const Duration(milliseconds: 210), () => adapter.send('data: {"text":"answer"}\n\ndata: [DONE]\n\n')),
    ];
    for (final timer in schedule) {
      addTearDown(timer.cancel);
    }
    final outcome = await pending;
    expect(outcome.error, isNull);
    expect(outcome.text, 'answer');
    expect(outcome.reasoningBlocks.single.text, 'abc');
    expect(seen.where((chunk) => chunk.isReasoning).length, 3);
    expect(adapter.client.closes, 1);
  });

  test('total deadline does not reset with continued SSE traffic', () async {
    final pending = run(const NetPolicy(firstEventMs: 400, idleMs: 400, totalMs: 110));
    await adapter.listening.future;
    adapter.send('data: {"text":"begin"}\n\n');
    final timer = Timer.periodic(const Duration(milliseconds: 10), (_) => adapter.send('data: {"reasoning":"thinking"}\n\n'));
    try {
      final outcome = await pending;
      expect(outcome.error?.kind, AiErrorKind.timeout);
      expect(outcome.error?.message, 'SSE total timeout');
      expect(outcome.text, 'begin');
      expect(adapter.client.closes, 1);
    } finally {
      timer.cancel();
    }
  });

  test('a stop racing timeout teardown wins and does not affect health', () async {
    final cancel = AiCancel();
    adapter.client.onClose = cancel.cancel;
    final outcome = await run(const NetPolicy(firstEventMs: 35), cancel: cancel);
    expect(cancel.cancelled, isTrue);
    expect(outcome.error?.kind, AiErrorKind.aborted);
    expect(outcome.attemptDetails.single.error?.kind, AiErrorKind.aborted);
    expect(health.statusOf('provider', 'model').lastError, isNull);
    expect(adapter.client.closes, 1);
  });
}

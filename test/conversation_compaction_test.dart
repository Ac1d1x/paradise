import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/compaction.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/conversation_compaction.dart';
import 'package:paradise/data/ai/conversation_model.dart' show ModelRef;
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai/tokenizer.dart'
    show estimateRequestTokens, estimateTokens;
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/l10n/x.dart' show L10n;
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 'summary-chat';
const _providerId = 'test-provider';
const _personaSystem = 'persona instructions';
const _summary = 'Earlier conversation summary.';
const _targetChars = 300;
const _summaryWindow = 32000;
const _lead = ModelRef(providerId: _providerId, modelId: 'lead');
const _fallback = ModelRef(providerId: _providerId, modelId: 'fallback');
const _summaryModel = 'summary';
const _missing = ModelRef(providerId: 'missing-provider', modelId: 'missing');

ModelEntry _model(String id, int contextWindow) =>
    ModelEntry(id: id, contextWindow: contextWindow, maxOutput: 4096);

class _Summarizer implements ProtocolClient {
  final requests = <ModelRequest>[];

  @override
  Stream<StreamChunk> stream(ModelRequest request) {
    requests.add(request);
    return Stream.value(const StreamChunk.text(_summary));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AiConfig config;
  late List<HistoryItem> items;
  Compaction? saved;
  late _Summarizer summarizer;
  var settings = const CompactionSettings();

  setUp(() async {
    saved = null;
    SharedPreferences.setMockInitialValues({});
    config = await AiConfig.load();
    addTearDown(config.dispose);
    config.addProvider(Provider(
      id: _providerId,
      name: 'Test provider',
      baseUrl: 'https://example.test/v1',
      models: [
        _model('lead', 256),
        _model('fallback', 64000),
        _model(_summaryModel, _summaryWindow),
      ],
    ));
    config.update(
      (s) => s.copyWith(
          retry: const RetryPolicy(maxRetries: 0, retryIntervalMs: 0)),
    );
    settings = const CompactionSettings(
      providerId: _providerId,
      modelId: _summaryModel,
      targetChars: _targetChars,
      triggerRatio: 0.5,
    );
    config.saveApiKey(_providerId, 'test-key');
    items = List.generate(
      10,
      (index) => HistoryItem(
        id: 'message-$index',
        role: index.isEven ? 'user' : 'assistant',
        content: 'message $index',
      ),
    );
    summarizer = _Summarizer();
    protocolOverride = (_) => summarizer;
    addTearDown(() => protocolOverride = null);
  });

  Future<List<ChatTurn>> rebuild(Compaction? checkpoint) async =>
      assembleTurns(items, checkpoint);

  ConversationCompaction session({
    ModelRef? lead = _lead,
    Future<List<ChatTurn>> Function(Compaction?)? history,
  }) =>
      ConversationCompaction(
        chatId: _chatId,
        config: () => config,
        settings: () => settings,
        leadModel: () => lead,
        systemPrompt: () => _personaSystem,
        historyItems: () => items,
        history: history ?? rebuild,
        checkpoint: () => saved,
        commit: (expected, next, valid) async {
          if (!identical(expected, saved) || !valid()) return false;
          saved = next;
          return true;
        },
      );

  test('prepare uses the routed window and a neutral summary system', () async {
    final compaction = session();
    final fullSystem = 'agent context ' * 100;

    await compaction.prepare(_personaSystem);
    settings = settings.copyWith(enabled: false);
    await compaction.prepare(fullSystem);
    expect(summarizer.requests, isEmpty);
    expect(saved, isNull);

    settings = settings.copyWith(enabled: true);
    final cancel = AiCancel();
    final turns = await compaction.prepare(fullSystem, cancel: cancel);

    final request = summarizer.requests.single;
    expect(request.modelId, _summaryModel);
    expect(request.system, contains('summarize chat transcripts'));
    expect(request.system, isNot(contains('persona')));
    expect(request.cancel, same(cancel));
    expect(request.effectiveMaxOutput, _targetChars);
    expect(saved?.upToMessageId, 'message-3');
    expect(partsToText(turns.first.content), contains(_summary));
    expect(turns.last.sourceId, items.last.id);
    expect(config.requestLog.entries.single.kind, 'compact');
  });

  test('90 percent staging keeps the completed prefix and commits once',
      () async {
    items = List.generate(
        10,
        (index) => HistoryItem(
              id: 'stage-$index',
              role: index.isEven ? 'user' : 'assistant',
              content: 'x' * 29,
            ));
    settings = settings.copyWith(triggerRatio: 0.55);
    final compaction = session();

    final before = await compaction.prepareWithStatus(_personaSystem);
    expect(before.compacted, isFalse);
    expect(saved, isNull);
    await compaction.prepareWithStatus(_personaSystem);
    await compaction.prepareWithStatus(_personaSystem);
    await Future<void>.delayed(Duration.zero);
    expect(summarizer.requests, hasLength(1));

    items.add(const HistoryItem(
      id: 'current-user',
      role: 'user',
      content: 'new turn',
    ));
    final after = await compaction.prepareWithStatus(_personaSystem);

    expect(after.compacted, isTrue);
    expect(saved?.upToMessageId, 'stage-9');
    expect(summarizer.requests, hasLength(1));
    expect(after.turns.last.sourceId, 'current-user');
  });

  test('overflow uses the given fallback and respects cancellation', () async {
    settings = settings.copyWith(enabled: false, modelId: 'missing-model');
    const checkpoint = Compaction(
      summary: 'previous summary',
      upToMessageId: 'message-1',
      reasoningDigest: '',
      createdAt: 0,
    );
    saved = checkpoint;
    final compaction = session();
    final stopped = AiCancel()..cancel();
    expect(await compaction.compact(_fallback, cancel: stopped), isNull);
    expect(summarizer.requests, isEmpty);
    expect(saved, same(checkpoint));

    final rebuilt = await compaction.compact(_fallback);
    final request = summarizer.requests.single;
    final prompt = partsToText(request.messages.single.content);
    expect(request.modelId, _fallback.modelId);
    expect(prompt, isNot(contains('User: message 0')));
    expect(prompt, isNot(contains('Assistant: message 1')));
    expect(saved?.summary, _summary);
    expect(partsToText(rebuilt!.first.content), contains(_summary));
  });

  test('inspect previews a checkpoint, lead window and real costs', () async {
    Future<List<ChatTurn>> historyWithMedia(Compaction? checkpoint) async => [
          ...await rebuild(checkpoint),
          const ChatTurn('user', [
            TextPart('attached'),
            ImagePart('payload', 'image/png',
                pixelWidth: 1024, pixelHeight: 1024),
          ]),
        ];

    final before = await historyWithMedia(null);
    final report = await session(history: historyWithMedia).inspect();
    final after = await historyWithMedia(Compaction(
      summary: report.summary,
      upToMessageId: 'message-3',
      reasoningDigest: '',
      createdAt: 0,
    ));

    expect(report.ok, isTrue);
    expect(report.chatId, _chatId);
    expect(report.model, _summaryModel);
    expect(report.contextWindow, 256);
    expect(report.wouldFire, isTrue);
    expect(report.beforeTokens,
        estimateRequestTokens(before, system: _personaSystem));
    expect(report.afterTokens,
        estimateRequestTokens(after, system: _personaSystem));
    expect(report.beforeChars,
        '${items.map((item) => item.content).join()}attached'.length);
    expect(report.afterChars,
        after.map((turn) => partsToText(turn.content)).join().length);
    expect(report.targetChars, _targetChars);
    expect(report.folded, 4);
    expect(report.kept, 6);
    expect(report.summary, _summary);
    expect(report.summaryChars, _summary.length);
    expect(report.summaryTokens, estimateTokens(_summary));
    expect(saved, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai.compaction.$_chatId'), isNull);
  });

  test('inspect reports preview errors without saving a checkpoint', () async {
    final failure = StateError('history cannot be rebuilt');
    final report = await session(history: (checkpoint) {
      if (checkpoint != null) throw failure;
      return rebuild(checkpoint);
    }).inspect();

    expect(report.ok, isFalse);
    expect(report.error, same(failure));
    expect(report.beforeTokens, report.afterTokens);
    expect(report.beforeChars, report.afterChars);
    expect(report.folded, 0);
    expect(report.kept, items.length);
    expect(saved, isNull);
  });

  test('inspect reports a missing route without attempting a summary',
      () async {
    settings = settings.copyWith(modelId: 'missing-model');
    final report = await session(lead: _missing).inspect();

    expect(report.ok, isFalse);
    expect(
        report.error,
        isA<AiError>()
            .having((error) => error.kind, 'kind', AiErrorKind.badRequest)
            .having((error) => error.message, 'message',
                L10n.current.aiSummaryNoNodes));
    expect(report.targetChars, _targetChars);
    expect(report.contextWindow, unknownContext);
    expect(report.model, isEmpty);
    expect(report.wouldFire, isFalse);
    expect(summarizer.requests, isEmpty);
    expect(saved, isNull);
  });
}

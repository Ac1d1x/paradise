import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/adapters.dart' show adapterOverride;
import 'package:paradise/data/ai/compaction.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/conversation_compaction.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/tokenizer.dart'
    show estimateRequestTokens, estimateTokens;
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/l10n/x.dart' show L10n;
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 'summary-chat';
const _providerId = 'test-provider';
const _personaSystem = 'persona instructions';
const _summary = 'Earlier conversation summary.';
const _targetChars = 300;
const _summaryWindow = 32000;
const _lead = ChainNode(id: 'lead', providerId: _providerId, modelId: 'lead');
const _fallback = ChainNode(
  id: 'fallback',
  providerId: _providerId,
  modelId: 'fallback',
);
const _summaryNode = ChainNode(
  id: 'summary',
  providerId: _providerId,
  modelId: 'summary',
);
const _missing = ChainNode(
  id: 'missing',
  providerId: 'missing-provider',
  modelId: 'missing',
);

ModelMeta _model(ChainNode node, int contextWindow) => ModelMeta(
      id: node.modelId,
      name: node.modelId,
      contextWindow: contextWindow,
      maxOutput: 4096,
      vision: false,
      textToImage: false,
      reasoning: false,
      source: ModelSource.manual,
    );

class _Summarizer implements ProviderAdapter {
  final requests = <StreamRequest>[];

  @override
  Stream<StreamChunk> stream(StreamRequest request) {
    requests.add(request);
    return Stream.value(const StreamChunk.text(_summary));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AiConfig config;
  late List<HistoryItem> items;
  late _Summarizer summarizer;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    config = await AiConfig.load();
    addTearDown(config.dispose);
    config.update(
      (settings) => settings.copyWith(
        providers: [
          Provider.defaults(
            id: _providerId,
            name: 'Test provider',
            models: [
              _model(_lead, 256),
              _model(_fallback, 64000),
              _model(_summaryNode, _summaryWindow),
            ],
          ),
        ],
        chain: const [_fallback],
        compaction: CompactionSettings(
          providerId: _providerId,
          modelId: _summaryNode.modelId,
          targetChars: _targetChars,
          triggerRatio: 0.5,
        ),
      ),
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
    adapterOverride = (_) => summarizer;
    addTearDown(() => adapterOverride = null);
  });

  Future<List<ChatTurn>> rebuild() async =>
      assembleTurns(items, config.compactionOf(_chatId));

  ConversationCompaction session({
    List<ChainNode> nodes = const [_missing, _lead],
    Future<List<ChatTurn>> Function()? history,
  }) =>
      ConversationCompaction(
        chatId: _chatId,
        config: () => config,
        nodes: () => nodes,
        systemPrompt: () => _personaSystem,
        historyItems: () => items,
        history: history ?? rebuild,
      );

  test('prepare uses the routed window and a neutral summary system',
      () async {
    final compaction = session();
    final fullSystem = 'agent context ' * 100;

    await compaction.prepare(_personaSystem);
    config.patchCompaction((settings) => settings.copyWith(enabled: false));
    await compaction.prepare(fullSystem);
    expect(summarizer.requests, isEmpty);
    expect(config.compactionOf(_chatId), isNull);

    config.patchCompaction((settings) => settings.copyWith(enabled: true));
    final cancel = AiCancel();
    final turns = await compaction.prepare(fullSystem, cancel: cancel);

    final request = summarizer.requests.single;
    expect(request.model, _summaryNode.modelId);
    expect(request.system, contains('summarize chat transcripts'));
    expect(request.system, isNot(contains('persona')));
    expect(request.cancel, same(cancel));
    expect(request.maxOutput, _targetChars);
    expect(config.compactionOf(_chatId)?.upToMessageId, 'message-3');
    expect(partsToText(turns.first.content), contains(_summary));
    expect(turns.last.sourceId, items.last.id);
    expect(config.requestLog.entries.single.kind, 'compact');
  });

  test('overflow uses the given fallback and respects cancellation', () async {
    config.patchCompaction(
      (settings) => settings.copyWith(enabled: false, modelId: 'missing-model'),
    );
    const checkpoint = Compaction(
      summary: 'previous summary',
      upToMessageId: 'message-1',
      reasoningDigest: '',
      createdAt: 0,
    );
    config.setCompaction(_chatId, checkpoint);
    final compaction = session();
    final stopped = AiCancel()..cancel();
    expect(await compaction.compact(_fallback, cancel: stopped), isNull);
    expect(summarizer.requests, isEmpty);
    expect(config.compactionOf(_chatId), same(checkpoint));

    final rebuilt = await compaction.compact(_fallback);
    final request = summarizer.requests.single;
    final prompt = partsToText(request.messages.single.content);
    expect(request.model, _fallback.modelId);
    expect(prompt, isNot(contains('User: message 0')));
    expect(prompt, contains('Assistant: message 1'));
    expect(config.compactionOf(_chatId)?.summary, _summary);
    expect(partsToText(rebuilt!.first.content), contains(_summary));
  });

  test('inspect reports saved checkpoint, summary window and real costs',
      () async {
    Future<List<ChatTurn>> historyWithMedia() async => [
          ...await rebuild(),
          const ChatTurn('user', [
            TextPart('attached'),
            ImagePart('payload', 'image/png',
                pixelWidth: 1024, pixelHeight: 1024),
          ]),
        ];

    final before = await historyWithMedia();
    final report = await session(history: historyWithMedia).inspect();
    final after = await historyWithMedia();

    expect(report.ok, isTrue);
    expect(report.chatId, _chatId);
    expect(report.model, _summaryNode.modelId);
    expect(report.contextWindow, _summaryWindow);
    expect(report.wouldFire, isFalse);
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
    expect(config.compactionOf(_chatId)?.upToMessageId, 'message-3');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai.compaction.$_chatId'), contains(_summary));
  });

  test('inspect reports rebuild errors without rolling back the checkpoint',
      () async {
    final failure = StateError('history cannot be rebuilt');
    final report = await session(history: () {
      if (config.compactionOf(_chatId) != null) throw failure;
      return rebuild();
    }).inspect();

    expect(report.ok, isFalse);
    expect(report.error, same(failure));
    expect(report.beforeTokens, report.afterTokens);
    expect(report.beforeChars, report.afterChars);
    expect(report.folded, 0);
    expect(report.kept, items.length);
    expect(config.compactionOf(_chatId)?.summary, _summary);
  });

  test('inspect reports a missing route without attempting a summary',
      () async {
    config.patchCompaction(
        (settings) => settings.copyWith(modelId: 'missing-model'));
    final report = await session(nodes: const [_missing]).inspect();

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
    expect(config.compactionOf(_chatId), isNull);
  });
}

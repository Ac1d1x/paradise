import '../../l10n/x.dart' show L10n;
import '../ai_config.dart' show AiConfig;
import 'adapter.dart' show ChatTurn;
import 'compaction.dart';
import 'content.dart' show partsToText;
import 'errors.dart' show AiCancel, AiError, AiErrorKind;
import 'provider_model.dart' show ChainNode, contextWindowOf, unknownContext;
import 'tokenizer.dart' show estimateTokens;

/// Compaction policy and diagnostics for one conversation, using live inputs.
class ConversationCompaction {
  const ConversationCompaction({
    required String chatId,
    required AiConfig? Function() config,
    required List<ChainNode> Function() nodes,
    required String Function() systemPrompt,
    required List<HistoryItem> Function() historyItems,
    required Future<List<ChatTurn>> Function() history,
  })  : _chatId = chatId,
        _config = config,
        _nodes = nodes,
        _systemPrompt = systemPrompt,
        _historyItems = historyItems,
        _history = history;

  final String _chatId;
  final AiConfig? Function() _config;
  final List<ChainNode> Function() _nodes;
  final String Function() _systemPrompt;
  final List<HistoryItem> Function() _historyItems;
  final Future<List<ChatTurn>> Function() _history;

  Future<List<ChatTurn>> prepare(String system, {AiCancel? cancel}) async {
    final turns = await _history();
    final config = _config();
    if (config == null) return turns;
    final lead = _leadNode(config);
    if (lead == null ||
        !config
            .planFor(turns: turns, system: system, node: lead)
            .needsCompaction) {
      return turns;
    }
    return await compact(lead, cancel: cancel) ?? turns;
  }

  Future<List<ChatTurn>?> compact(ChainNode? fallback,
      {AiCancel? cancel}) async {
    final config = _config();
    final node = config?.summaryNode(fallback);
    if (config == null || node == null) return null;
    try {
      final result = await _compactAndRebuild(
        config,
        node,
        _systemPrompt(),
        _historyItems(),
        cancel: cancel,
      );
      return result.turns;
    } catch (_) {
      return null;
    }
  }

  /// Runs real compaction and reports how the saved checkpoint changes the request.
  Future<CompactionReport> inspect() async {
    final started = DateTime.now();
    final config = _config();
    final system = _systemPrompt();
    final items = _historyItems();
    final before = await _history();
    final node = config?.summaryNode(_leadNode(config));
    final window = config == null || node == null
        ? unknownContext
        : contextWindowOf(config.settings, node);
    final beforeTokens = estimateRequestTokens(before, system: system);

    int elapsedMs() => DateTime.now().difference(started).inMilliseconds;
    bool wouldFire() =>
        config != null &&
        node != null &&
        needsCompaction(
          before,
          window,
          config.settings.compaction.triggerRatio,
          system: system,
        );

    CompactionReport fail(Object error) {
      final beforeChars = _transcriptChars(before);
      return CompactionReport(
        chatId: _chatId,
        ok: false,
        error: error,
        beforeTokens: beforeTokens,
        afterTokens: beforeTokens,
        beforeChars: beforeChars,
        afterChars: beforeChars,
        summaryChars: 0,
        summaryTokens: 0,
        targetChars: config?.settings.compaction.targetChars ?? 0,
        folded: 0,
        kept: items.length,
        model: node?.modelId ?? '',
        contextWindow: window,
        wouldFire: wouldFire(),
        ms: elapsedMs(),
      );
    }

    if (config == null || node == null) {
      return fail(
          AiError(AiErrorKind.badRequest, L10n.current.aiSummaryNoNodes));
    }

    try {
      final (:checkpoint, turns: after) = await _compactAndRebuild(
        config,
        node,
        system,
        items,
      );
      final cut =
          items.indexWhere((item) => item.id == checkpoint.upToMessageId);
      final folded = cut < 0 ? 0 : cut + 1;
      return CompactionReport(
        chatId: _chatId,
        ok: true,
        beforeTokens: beforeTokens,
        afterTokens: estimateRequestTokens(after, system: system),
        beforeChars: _transcriptChars(before),
        afterChars: _transcriptChars(after),
        summaryChars: checkpoint.summary.length,
        summaryTokens: estimateTokens(checkpoint.summary),
        targetChars: config.settings.compaction.targetChars,
        folded: folded,
        kept: items.length - folded,
        model: node.modelId,
        contextWindow: window,
        wouldFire: wouldFire(),
        ms: elapsedMs(),
        summary: checkpoint.summary,
      );
    } catch (error) {
      return fail(error);
    }
  }

  ChainNode? _leadNode(AiConfig config) =>
      config.gateway.plan(nodes: _nodes()).targets.firstOrNull?.node;

  Future<({Compaction checkpoint, List<ChatTurn> turns})> _compactAndRebuild(
    AiConfig config,
    ChainNode node,
    String system,
    List<HistoryItem> items, {
    AiCancel? cancel,
  }) async {
    final checkpoint = await compactHistory(
      gateway: config.gateway,
      system: system,
      history: items,
      previous: config.compactionOf(_chatId),
      node: node,
      targetChars: config.settings.compaction.targetChars,
      cancel: cancel,
    );
    config.setCompaction(_chatId, checkpoint);
    final turns = await _history();
    return (checkpoint: checkpoint, turns: turns);
  }

  static int _transcriptChars(List<ChatTurn> turns) {
    var total = 0;
    for (final turn in turns) {
      total += partsToText(turn.content).length;
    }
    return total;
  }
}

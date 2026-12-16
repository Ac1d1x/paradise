import '../../l10n/x.dart' show L10n;
import '../ai_config.dart' show AiConfig;
import 'compaction.dart';
import 'content.dart' show partsToText;
import 'conversation_model.dart' show ModelRef;
import 'errors.dart' show AiCancel, AiError, AiErrorKind;
import 'schema.dart'
    show ModelParams, Provider, contextWindowOf, findModel, findProvider, unknownContext;
import 'tokenizer.dart'
    show estimateRequestTokens, estimateTokens, needsCompaction;
import 'wire.dart' show ChatTurn;

/// Compaction policy and diagnostics for one conversation.
class ConversationCompaction {
  const ConversationCompaction({
    required String chatId,
    required AiConfig? Function() config,
    required CompactionSettings Function() settings,
    required ModelRef? Function() leadModel,
    required String Function() systemPrompt,
    required List<HistoryItem> Function() historyItems,
    required Future<List<ChatTurn>> Function() history,
  })  : _chatId = chatId,
        _config = config,
        _settings = settings,
        _leadModel = leadModel,
        _systemPrompt = systemPrompt,
        _historyItems = historyItems,
        _history = history;

  final String _chatId;
  final AiConfig? Function() _config;
  final CompactionSettings Function() _settings;
  final ModelRef? Function() _leadModel;
  final String Function() _systemPrompt;
  final List<HistoryItem> Function() _historyItems;
  final Future<List<ChatTurn>> Function() _history;

  Future<List<ChatTurn>> prepare(String system, {AiCancel? cancel}) async =>
      (await prepareWithStatus(system, cancel: cancel)).turns;

  Future<({List<ChatTurn> turns, bool compacted})> prepareWithStatus(
    String system, {
    AiCancel? cancel,
    Future<void> Function(ModelRef?)? onCompacting,
  }) async {
    final turns = await _history();
    final config = _config();
    final cp = _settings();
    if (config == null || !cp.enabled) {
      return (turns: turns, compacted: false);
    }
    final lead = _leadModel();
    if (lead == null) return (turns: turns, compacted: false);
    final window =
        contextWindowOf(config.settings, lead.providerId, lead.modelId);
    if (window <= 0 ||
        !needsCompaction(turns, window, cp.triggerRatio, system: system)) {
      return (turns: turns, compacted: false);
    }
    final rebuilt =
        await compact(lead, cancel: cancel, onCompacting: onCompacting);
    if (rebuilt == null) return (turns: turns, compacted: false);
    return (turns: rebuilt, compacted: true);
  }

  Future<List<ChatTurn>?> compact(
    ModelRef? fallback, {
    AiCancel? cancel,
    Future<void> Function(ModelRef?)? onCompacting,
  }) async {
    final config = _config();
    if (config == null) return null;
    final resolved = _resolveSummaryTarget(config, fallback);
    if (resolved == null) return null;
    final items = _historyItems();
    if (compactableSlice(items, config.compactionOf(_chatId)).isEmpty) {
      return null;
    }
    final sidecar = onCompacting == null
        ? null
        : onCompacting(fallback).catchError((_) {});
    try {
      final result = await _compactAndRebuild(
        config,
        resolved.provider,
        resolved.modelId,
        items,
        cancel: cancel,
      );
      if (sidecar != null) await sidecar;
      return result.turns;
    } catch (_) {
      if (sidecar != null) await sidecar;
      return null;
    }
  }

  Future<CompactionReport> inspect() async {
    final started = DateTime.now();
    final config = _config();
    final cp = _settings();
    final system = _systemPrompt();
    final items = _historyItems();
    final before = await _history();
    final resolved = config == null
        ? null
        : _resolveSummaryTarget(config, _leadModel());
    final window = config == null || resolved == null
        ? unknownContext
        : contextWindowOf(config.settings, resolved.provider.id, resolved.modelId);
    final beforeTokens = estimateRequestTokens(before, system: system);

    int elapsedMs() => DateTime.now().difference(started).inMilliseconds;
    bool wouldFire() =>
        config != null &&
        resolved != null &&
        window > 0 &&
        needsCompaction(before, window, cp.triggerRatio, system: system);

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
        targetChars: cp.targetChars,
        folded: 0,
        kept: items.length,
        model: resolved?.modelId ?? '',
        contextWindow: window,
        wouldFire: wouldFire(),
        ms: elapsedMs(),
      );
    }

    if (config == null || resolved == null) {
      return fail(AiError(AiErrorKind.badRequest, L10n.current.aiSummaryNoNodes));
    }

    try {
      final (:checkpoint, turns: after) = await _compactAndRebuild(
        config,
        resolved.provider,
        resolved.modelId,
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
        targetChars: cp.targetChars,
        folded: folded,
        kept: items.length - folded,
        model: resolved.modelId,
        contextWindow: window,
        wouldFire: wouldFire(),
        ms: elapsedMs(),
        summary: checkpoint.summary,
      );
    } catch (error) {
      return fail(error);
    }
  }

  ({Provider provider, String modelId})? _resolveSummaryTarget(
    AiConfig config,
    ModelRef? fallback,
  ) {
    final cp = _settings();
    if (cp.providerId.isNotEmpty && cp.modelId.isNotEmpty) {
      final p = findProvider(config.settings, cp.providerId);
      if (p != null &&
          p.enabled &&
          config.hasUsableKey(p.id) &&
          findModel(config.settings, p.id, cp.modelId) != null) {
        return (provider: p, modelId: cp.modelId);
      }
    }
    final fb = fallback ?? _leadModel();
    if (fb == null) return null;
    final p = findProvider(config.settings, fb.providerId);
    if (p == null || !p.enabled || !config.hasUsableKey(p.id)) return null;
    return (provider: p, modelId: fb.modelId);
  }

  Future<({Compaction checkpoint, List<ChatTurn> turns})> _compactAndRebuild(
    AiConfig config,
    Provider provider,
    String modelId,
    List<HistoryItem> items, {
    AiCancel? cancel,
  }) async {
    final cp = _settings();
    final checkpoint = await compactHistory(
      gateway: config.gateway,
      history: items,
      previous: config.compactionOf(_chatId),
      provider: provider,
      modelId: modelId,
      targetChars: cp.targetChars,
      params: ModelParams(reasoning: cp.reasoning),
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

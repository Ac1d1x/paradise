import '../../l10n/x.dart' show L10n;
import '../ai_config.dart' show AiConfig;
import 'compaction.dart';
import 'content.dart' show partsToText;
import 'conversation_model.dart' show ModelRef;
import 'errors.dart' show AiCancel, AiError, AiErrorKind;
import 'schema.dart'
    show ModelParams, Provider, contextWindowOf, unknownContext;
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
    required Future<List<ChatTurn>> Function(Compaction?) history,
    required Compaction? Function() checkpoint,
    required Future<bool> Function(Compaction?, Compaction, bool Function())
        commit,
  })  : _chatId = chatId,
        _config = config,
        _settings = settings,
        _leadModel = leadModel,
        _systemPrompt = systemPrompt,
        _historyItems = historyItems,
        _history = history,
        _checkpoint = checkpoint,
        _commit = commit;

  final String _chatId;
  final AiConfig? Function() _config;
  final CompactionSettings Function() _settings;
  final ModelRef? Function() _leadModel;
  final String Function() _systemPrompt;
  final List<HistoryItem> Function() _historyItems;
  final Future<List<ChatTurn>> Function(Compaction?) _history;
  final Compaction? Function() _checkpoint;
  final Future<bool> Function(Compaction?, Compaction, bool Function()) _commit;

  Future<List<ChatTurn>> prepare(String system, {AiCancel? cancel}) async =>
      (await prepareWithStatus(system, cancel: cancel)).turns;

  Future<({List<ChatTurn> turns, bool compacted})> prepareWithStatus(
    String system, {
    AiCancel? cancel,
  }) async {
    final turns = await _history(_checkpoint());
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
    final rebuilt = await compact(lead, cancel: cancel);
    if (rebuilt == null) return (turns: turns, compacted: false);
    return (turns: rebuilt, compacted: true);
  }

  Future<List<ChatTurn>?> compact(
    ModelRef? fallback, {
    AiCancel? cancel,
  }) async {
    final config = _config();
    if (config == null) return null;
    final resolved =
        config.summaryTarget(_settings(), fallback ?? _leadModel());
    if (resolved == null) return null;
    final previous = _checkpoint();
    final items = _historyItems();
    if (compactableSlice(items, previous).isEmpty) return null;

    bool valid() {
      if (cancel?.cancelled == true || !identical(_config(), config)) {
        return false;
      }
      final current = _historyItems();
      if (current.length != items.length) return false;
      for (var i = 0; i < items.length; i++) {
        final a = items[i];
        final b = current[i];
        if (a.id != b.id ||
            a.time != b.time ||
            a.role != b.role ||
            a.content != b.content) {
          return false;
        }
      }
      return true;
    }

    try {
      final checkpoint = await _summarize(
          config, resolved.provider, resolved.modelId, items, previous,
          cancel: cancel);
      if (!await _commit(previous, checkpoint, valid)) return null;
      return await _history(checkpoint);
    } catch (_) {
      return null;
    }
  }

  Future<CompactionReport> inspect() async {
    final started = DateTime.now();
    final config = _config();
    final cp = _settings();
    final system = _systemPrompt();
    final items = _historyItems();
    final previous = _checkpoint();
    final before = await _history(previous);
    final lead = _leadModel();
    final resolved = config?.summaryTarget(cp, lead);
    final window = config == null || lead == null
        ? unknownContext
        : contextWindowOf(config.settings, lead.providerId, lead.modelId);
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
      return fail(
          AiError(AiErrorKind.badRequest, L10n.current.aiSummaryNoNodes));
    }

    try {
      final checkpoint =
          compactableSlice(items, previous).isEmpty && previous != null
              ? previous
              : await _summarize(
                  config, resolved.provider, resolved.modelId, items, previous);
      final after = await _history(checkpoint);
      final folded =
          compactionCutIndex(items, checkpoint).clamp(0, items.length);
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

  Future<Compaction> _summarize(AiConfig config, Provider provider,
          String modelId, List<HistoryItem> items, Compaction? previous,
          {AiCancel? cancel}) =>
      compactHistory(
        gateway: config.gateway,
        history: items,
        previous: previous,
        provider: provider,
        modelId: modelId,
        targetChars: _settings().targetChars,
        params: ModelParams(reasoning: _settings().reasoning),
        cancel: cancel,
      );

  static int _transcriptChars(List<ChatTurn> turns) {
    var total = 0;
    for (final turn in turns) {
      total += partsToText(turn.content).length;
    }
    return total;
  }
}

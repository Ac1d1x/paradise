import 'dart:async';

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

class StagedCompaction {
  StagedCompaction({
    required this.base,
    required this.prefix,
    required this.signature,
    required this.generation,
    required this.cancel,
    required this.future,
  });

  final Compaction? base;
  final List<HistoryItem> prefix;
  final String signature;
  final int generation;
  final AiCancel cancel;
  final Future<Compaction> future;
}

/// Compaction policy and diagnostics for one conversation.
class ConversationCompaction {
  ConversationCompaction({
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
    Map<String, StagedCompaction>? staged,
    int Function()? generation,
    bool Function()? headless,
    void Function()? invalidate,
  })  : _chatId = chatId,
        _config = config,
        _settings = settings,
        _leadModel = leadModel,
        _systemPrompt = systemPrompt,
        _historyItems = historyItems,
        _history = history,
        _checkpoint = checkpoint,
        _commit = commit,
        _staged = staged ?? <String, StagedCompaction>{},
        _generation = generation ?? _zeroGeneration,
        _headless = headless ?? _notHeadless,
        _invalidate = invalidate ?? _ignoreInvalidation;

  final String _chatId;
  final AiConfig? Function() _config;
  final CompactionSettings Function() _settings;
  final ModelRef? Function() _leadModel;
  final String Function() _systemPrompt;
  final List<HistoryItem> Function() _historyItems;
  final Future<List<ChatTurn>> Function(Compaction?) _history;
  final Compaction? Function() _checkpoint;
  final Future<bool> Function(Compaction?, Compaction, bool Function()) _commit;
  final Map<String, StagedCompaction> _staged;
  final int Function() _generation;
  final bool Function() _headless;
  final void Function() _invalidate;
  static int _zeroGeneration() => 0;
  static bool _notHeadless() => false;
  static void _ignoreInvalidation() {}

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
    if (window <= 0) {
      return (turns: turns, compacted: false);
    }
    final requestTokens = estimateRequestTokens(turns, system: system);
    final threshold = window * cp.triggerRatio;
    if (cp.enabled &&
        !_headless() &&
        requestTokens >= threshold * 0.9 &&
        requestTokens < threshold) {
      _startStaged(config, lead, cp, window);
    }
    if (requestTokens <= threshold) return (turns: turns, compacted: false);
    final stage = _staged[_chatId];
    List<ChatTurn>? stagedTurns;
    if (stage != null && _stageValid(stage, config, lead, cp, window)) {
      try {
        late final Compaction checkpoint;
        void cancelStaged() => stage.cancel.cancel();
        cancel?.addListener(cancelStaged);
        try {
          checkpoint = await stage.future;
        } finally {
          cancel?.removeListener(cancelStaged);
        }
        if (cancel?.cancelled == true ||
            !_stageValid(stage, config, lead, cp, window)) {
          return await _fallback(lead, cancel);
        }
        if (await _commit(stage.base, checkpoint,
            () => _stageValid(stage, config, lead, cp, window))) {
          if (identical(_staged[_chatId], stage)) _staged.remove(_chatId);
          final rebuilt = await _history(checkpoint);
          stagedTurns = rebuilt;
          if (!needsCompaction(rebuilt, window, cp.triggerRatio,
              system: system)) {
            return (turns: rebuilt, compacted: true);
          }
        }
      } catch (_) {
        final current = _staged[_chatId];
        if (current != null && !identical(current, stage)) {
          return (turns: await _history(_checkpoint()), compacted: false);
        }
        if (identical(current, stage)) _staged.remove(_chatId);
      }
    }
    final rebuilt = await compact(lead, cancel: cancel);
    if (rebuilt == null) {
      return (turns: stagedTurns ?? turns, compacted: stagedTurns != null);
    }
    return (turns: rebuilt, compacted: true);
  }

  void _startStaged(
      AiConfig config, ModelRef lead, CompactionSettings cp, int window) {
    final previous = _checkpoint();
    final items = _historyItems();
    final start = compactionCutIndex(items, previous);
    final first = start < 0 ? 0 : start;
    var anchor = -1;
    for (var i = items.length - 1; i >= first; i--) {
      if (items[i].role == 'assistant') {
        anchor = i;
        break;
      }
    }
    if (anchor < first) return;
    final prefix =
        List<HistoryItem>.unmodifiable(items.sublist(first, anchor + 1));
    if (prefix.fold<int>(0, (sum, item) => sum + item.content.length) < 256) {
      return;
    }
    final resolved = config.summaryTarget(cp, lead);
    if (resolved == null) return;
    final signature = _signature(config, lead, cp, window, resolved);
    final existing = _staged[_chatId];
    if (existing != null && _stageValid(existing, config, lead, cp, window)) {
      return;
    }
    existing?.cancel.cancel();
    final generation = _generation();
    final token = AiCancel();
    final future = compactHistory(
      gateway: config.gateway,
      history: items,
      previous: previous,
      provider: resolved.provider,
      modelId: resolved.modelId,
      targetChars: cp.targetChars,
      params: ModelParams(reasoning: cp.reasoning),
      upToMessageId: items[anchor].id,
      cancel: token,
    );
    final stage = StagedCompaction(
      base: previous,
      prefix: prefix,
      signature: signature,
      generation: generation,
      cancel: token,
      future: future,
    );
    _staged[_chatId] = stage;
    unawaited(future.then<void>((_) {}, onError: (Object _) {
      if (identical(_staged[_chatId], stage)) _staged.remove(_chatId);
    }));
  }

  bool _stageValid(StagedCompaction stage, AiConfig config, ModelRef lead,
      CompactionSettings cp, int window) {
    final current = _historyItems();
    final cut = compactionCutIndex(current, stage.base);
    final start = cut < 0 ? 0 : cut;
    final at =
        current.indexWhere((item) => item.id == stage.prefix.last.id, start);
    final resolved = config.summaryTarget(cp, lead);
    final signature = _signature(config, lead, cp, window, resolved);
    return identical(_staged[_chatId], stage) &&
        !stage.cancel.cancelled &&
        identical(_config(), config) &&
        _settings().toJson().toString() == cp.toJson().toString() &&
        _sameModel(_leadModel(), lead) &&
        stage.generation == _generation() &&
        identical(_checkpoint(), stage.base) &&
        at >= start &&
        _sameItems(stage.prefix, current.sublist(start, at + 1)) &&
        signature == stage.signature;
  }

  String _signature(AiConfig config, ModelRef? lead, CompactionSettings cp,
          int window, ({Provider provider, String modelId})? resolved) =>
      [
        cp.toJson(),
        lead?.providerId,
        lead?.modelId,
        window,
        resolved?.provider.toJson(),
        resolved?.modelId,
      ].join('|');

  static bool _sameModel(ModelRef? a, ModelRef b) =>
      a?.providerId == b.providerId && a?.modelId == b.modelId;

  static bool _sameItems(List<HistoryItem> a, List<HistoryItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].time != b[i].time ||
          a[i].role != b[i].role ||
          a[i].content != b[i].content ||
          a[i].fingerprint != b[i].fingerprint) {
        return false;
      }
    }
    return true;
  }

  Future<({List<ChatTurn> turns, bool compacted})> _fallback(
      ModelRef lead, AiCancel? cancel) async {
    final rebuilt = await compact(lead, cancel: cancel);
    return (
      turns: rebuilt ?? await _history(_checkpoint()),
      compacted: rebuilt != null
    );
  }

  Future<List<ChatTurn>?> compact(
    ModelRef? fallback, {
    AiCancel? cancel,
  }) async {
    _invalidate();
    final config = _config();
    if (config == null) return null;
    final resolved =
        config.summaryTarget(_settings(), fallback ?? _leadModel());
    if (resolved == null) return null;
    final cp = _settings();
    final lead = fallback ?? _leadModel();
    final window = lead == null
        ? 0
        : contextWindowOf(config.settings, lead.providerId, lead.modelId);
    final signature =
        _signature(config, lead, cp, window, config.summaryTarget(cp, lead));
    final previous = _checkpoint();
    final items = _historyItems();
    if (compactableSlice(items, previous).isEmpty) return null;

    bool valid() {
      if (cancel?.cancelled == true ||
          !identical(_config(), config) ||
          _settings().toJson().toString() != cp.toJson().toString() ||
          signature !=
              _signature(
                  config,
                  lead,
                  _settings(),
                  lead == null
                      ? 0
                      : contextWindowOf(
                          config.settings, lead.providerId, lead.modelId),
                  config.summaryTarget(_settings(), lead))) {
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
          {AiCancel? cancel, String? upToMessageId}) =>
      compactHistory(
        gateway: config.gateway,
        history: items,
        previous: previous,
        provider: provider,
        modelId: modelId,
        targetChars: _settings().targetChars,
        params: ModelParams(reasoning: _settings().reasoning),
        upToMessageId: upToMessageId,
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

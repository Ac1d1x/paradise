import 'package:flutter/foundation.dart' show ValueNotifier;
import 'dart:async';

import '../ai/conversation_model.dart' show ModelRef;
import '../ai/errors.dart' show AiCancel;
import '../ai_config.dart';
import '../conversation/chat_persistence.dart';
import '../models.dart';
import '../settings/store_settings.dart';
import 'memory_gardener.dart';
import 'recall_models.dart';
import 'recall_distill_result.dart';
import 'recall_settings.dart';
import 'recall_store.dart';
import 'recall_topic_router.dart';
import 'recall_vector_indexer.dart';
import 'embedding/embedder.dart';

class RecallCoordinator {
  RecallCoordinator({
    required this.persistence,
    required this.chats,
    required this.ai,
    required this.settings,
    required this.nowMs,
    required this.nextId,
    required this.markBackupDirty,
    required this.bump,
    required this.leadModelFor,
    required this.isHeadless,
  });

  final ChatPersistence persistence;
  final List<Chat> Function() chats;
  final AiConfig? Function() ai;
  final StoreSettings settings;
  final int Function() nowMs;
  final String Function() nextId;
  final void Function() markBackupDirty;
  final void Function() bump;
  final ModelRef? Function(Chat chat) leadModelFor;
  final bool Function() isHeadless;
  RecallVectorIndexer? _vectorIndexer;
  final Map<String, Future<RecallDistillResult>> _automaticJobs = {};
  final Map<String, int> _retryAfterMs = {};
  final Map<String, int> _retryAttempts = {};
  Future<void> _automaticTail = Future.value();
  int _configurationGeneration = 0;

  RecallStore? get store => persistence.recall;
  late final MemoryGardener gardener = MemoryGardener(
      store: store!,
      nowMs: nowMs,
      nextId: nextId,
      leadModelFor: leadModelFor,
      commit: persistence.committed);

  /// Local topic routing over derived card vectors (pure, never backed up).
  late final RecallTopicRouter topicRouter = RecallTopicRouter(
    store: store!,
    vectors: persistence.recallVectors,
    modelTag: RecallEmbeddingRuntime.modelTag,
    dimension: 512,
    minCosine: settings.recall.minCosine,
  );

  /// Whole-warehouse curation and dynamic topic fission.
  late final TopicCurator topicCurator = TopicCurator(
    store: store!,
    router: topicRouter,
    targetFor: (config, fallback) {
      final chat = _curateChat();
      return config.summaryTarget(
          settings.compaction, fallback ?? (chat == null ? null : leadModelFor(chat)));
    },
    ai: ai,
    nextId: nextId,
    nowMs: nowMs,
    commit: persistence.committed,
  );
  Chat? _curateChat() {
    for (final chat in chats()) {
      if (persistence.owns(chat)) return chat;
    }
    return null;
  }

  void settingsChanged(RecallSettings previous) {
    if (store == null) return;
    final current = settings.recall;
    if (previous.enabled && !current.enabled ||
        previous.autoDistill && !current.autoDistill) {
      gardener.cancelJobs(includeManual: !current.enabled);
    }
    if (previous.toJson().toString() != current.toJson().toString()) {
      configurationChanged();
    }
  }

  void configurationChanged() {
    _configurationGeneration++;
    if (store == null) return;
    gardener.cancelJobs(includeManual: false);
    _retryAfterMs.clear();
    _retryAttempts.clear();
    resume();
  }

  void resume() {
    if (settings.recall.hybridEnabled && !isHeadless()) {
      unawaited(indexVectors());
    }
    if (!settings.recall.autoDistill) return;
    for (final chat in chats()) {
      if (store?.checkpoint(chat.id) != null) checkpointCommitted(chat);
    }
  }

  void checkpointCommitted(Chat chat) {
    if (!settings.recall.autoDistill || store == null) return;
    if (gardener.isRunning(chat.id)) {
      // A rapid off/on cycle can leave the cancelled request draining.
      unawaited(gardener.idle(chat.id).then((_) async {
        if (persistence.owns(chat)) await distill(chat);
      }));
      return;
    }
    unawaited(distill(chat));
  }

  Future<bool> distill(Chat chat,
      {bool manual = false, AiCancel? cancel}) async {
    final result = await distillResult(chat, manual: manual, cancel: cancel);
    return result.status == RecallDistillStatus.updated ||
        result.status == RecallDistillStatus.processed;
  }

  Future<RecallDistillResult> distillResult(Chat chat,
      {bool manual = false, AiCancel? cancel}) async {
    if (!settings.recall.enabled ||
        (!manual && !settings.recall.autoDistillOnCompact)) {
      return const RecallDistillResult(RecallDistillStatus.disabled);
    }
    final config = ai();
    final recall = store;
    if (config == null || recall == null) {
      return const RecallDistillResult(RecallDistillStatus.noModel);
    }
    final interaction = chat.human;
    bool enabled() => settings.recall.innerMonologueEnabled;
    final monologueEnabled = enabled();
    Future<RecallDistillResult> run() => gardener.distill(
          chat: chat,
          ai: config,
          settings: settings.compaction,
          manual: manual,
          monologueEnabled: monologueEnabled,
          cancel: cancel,
          owns: () =>
              persistence.owns(chat) &&
              identical(chat.human, interaction) &&
              identical(config, ai()) &&
              monologueEnabled == enabled(),
          onCommitted: () {
            markBackupDirty();
            bump();
            unawaited(indexVectors());
            unawaited(routeNewAtoms(chat.id));
          },
        );
    if (manual) return run();
    if (nowMs() < (_retryAfterMs[chat.id] ?? 0)) {
      return const RecallDistillResult(RecallDistillStatus.failed);
    }
    final existing = _automaticJobs[chat.id];
    if (existing != null) return existing;
    final generation = _configurationGeneration;
    final previous = _automaticTail;
    final gate = Completer<void>();
    _automaticTail = gate.future;
    late final Future<RecallDistillResult> job;
    job = () async {
      await previous;
      try {
        if (generation != _configurationGeneration) {
          return const RecallDistillResult(RecallDistillStatus.cancelled);
        }
        final result = await run();
        if (result.status == RecallDistillStatus.failed ||
            result.status == RecallDistillStatus.conflict) {
          final attempt = (_retryAttempts[chat.id] ?? 0) + 1;
          _retryAttempts[chat.id] = attempt;
          final delay = Duration(minutes: 1 << (attempt - 1).clamp(0, 4));
          _retryAfterMs[chat.id] = nowMs() + delay.inMilliseconds;
        } else if (result.status == RecallDistillStatus.updated ||
            result.status == RecallDistillStatus.processed ||
            result.status == RecallDistillStatus.nothingNew) {
          _retryAttempts.remove(chat.id);
          _retryAfterMs.remove(chat.id);
        }
        return result;
      } finally {
        gate.complete();
        if (identical(_automaticJobs[chat.id], job)) {
          _automaticJobs.removeWhere((key, _) => key == chat.id);
        }
        if (generation != _configurationGeneration &&
            settings.recall.autoDistill &&
            persistence.owns(chat) &&
            store?.checkpoint(chat.id) != null) {
          scheduleMicrotask(() {
            checkpointCommitted(chat);
          });
        }
      }
    }();
    _automaticJobs[chat.id] = job;
    return job;
  }

  Future<void> waitForAutomatic() async {
    while (_automaticJobs.isNotEmpty) {
      await Future.wait(_automaticJobs.values);
    }
  }

  bool _stopped = false;
  Future<void> stopAndDrain() async {
    _stopped = true;
    await _vectorIndexer?.stopAndDrain();
    await gardener.stopAndDrain();
    await waitForAutomatic();
  }

  Future<void> saveAtom(RecallAtom atom) async {
    await _save(atom.scope, (recall) => recall.saveAtom(atom));
    unawaited(indexVectors());
  }

  Future<void> deleteAtom(RecallAtom atom) =>
      _save(atom.scope, (recall) => recall.deleteAtom(atom));
  Future<void> saveProfile(RecallProfile profile) =>
      _save(profile.scope, (recall) => recall.saveProfile(profile));

  Future<void> _save(
      String scope, Future<void> Function(RecallStore) operation) async {
    final recall = store;
    if (recall == null) throw StateError('Recall storage is unavailable');
    final chat = chats().where((item) => item.id == scope).firstOrNull;
    await persistence.committed(() {
      if (scope != globalRecallScope &&
          (chat == null || !persistence.owns(chat))) {
        throw const RecallConflict();
      }
      return operation(recall);
    });
    markBackupDirty();
    bump();
  }

  final vectorProgress = ValueNotifier<int>(0);

  RecallVectorIndexer? get vectorIndexer {
    final recallStore = store;
    final vectors = persistence.recallVectors;
    if (recallStore == null || vectors == null) return null;
    return _vectorIndexer ??= RecallVectorIndexer(
      recall: recallStore,
      vectors: vectors,
      enabled: () =>
          !isHeadless() &&
          settings.recall.enabled &&
          settings.recall.hybridEnabled,
      modelTag: () => RecallEmbeddingRuntime.modelTag,
      modelGeneration: () => RecallEmbeddingRuntime.generation,
      ensureModel: () async {
        await RecallEmbeddingRuntime.ensureLoaded();
      },
      embed: RecallEmbeddingRuntime.embed,
      embedBatch: (texts) => RecallEmbeddingRuntime.embedBatch(texts),
      nowMs: nowMs,
      onChanged: () => vectorProgress.value++,
    );
  }

  Future<void> indexVectors({bool rebuild = false}) async {
    if (_stopped || !settings.recall.hybridEnabled || isHeadless()) return;
    try {
      await vectorIndexer?.schedule(rebuild: rebuild);
    } catch (_) {
      // Derived vectors can be retried without affecting committed memories.
    }
  }

  Future<void> rebuildVectorIndex() => indexVectors(rebuild: true);

  // ------------------------------------------------- topic warehouse routing

  /// Route freshly distilled ungrouped cards into matching topic warehouses
  /// with local vectors, then queue full-warehouse curation for any warehouse
  /// that crossed the capacity threshold. Failures never break the caller.
  Future<void> routeNewAtoms(String scope) async {
    final recall = store;
    if (recall == null || _stopped) return;
    try {
      final loose =
          recall.atomsByTopic(scope, null).where((a) => !a.locked).toList();
      for (final atom in loose) {
        final topicId = await topicRouter.routeAtomToTopic(atom);
        if (topicId == null || _stopped) continue;
        await saveAtom(atom.copyWith(topicId: topicId));
      }
      await _queueOversizedCurations(scope);
    } catch (_) {
      // Routing is a best-effort enrichment over committed memories.
    }
  }

  Future<void> _queueOversizedCurations(String scope) async {
    final recall = store;
    if (recall == null || _stopped) return;
    final cap = recall.settings.topicAtomCap;
    final oversized = [
      for (final topic in recall.topics(scope))
        if (recall.atomsByTopic(scope, topic.id).length >= cap) topic.id,
    ];
    if (oversized.isNotEmpty) {
      unawaited(topicCurator.scheduleCurations(oversized,
          scope: scope, cancel: null));
    }
    if (recall.atomsByTopic(scope, null).length >=
        TopicCurator.ungroupedCurateThreshold) {
      unawaited(topicCurator.curateUngrouped(scope).then<void>((_) {},
          onError: (Object _) {}));
    }
  }

  /// Manual whole-warehouse curation entry (Wave 3 UI / tests).
  /// Returns the ids of warehouses that were queued for curation.
  Future<List<String>> curateTopics(Chat chat) async {
    final recall = store;
    if (recall == null) return const [];
    final cap = recall.settings.topicAtomCap;
    final targets = [
      for (final topic in recall.topics(chat.id))
        if (recall.atomsByTopic(chat.id, topic.id).length >= cap) topic.id,
    ];
    await topicCurator.scheduleCurations(targets, scope: chat.id);
    return targets;
  }

  /// Manual ungrouped-buffer sorting entry (Wave 3 UI / tests).
  Future<bool> curateUngroupedAtoms(Chat chat) =>
      topicCurator.curateUngrouped(chat.id);
}

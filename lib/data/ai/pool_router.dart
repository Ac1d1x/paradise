import 'dart:math' as math;

import 'executor.dart';
import 'schema.dart';

/// Weighted model pool with per-conversation sticky routing.
///
/// For any [sessionId] (chatId), the router keeps binding to the last
/// successful [PoolEntry] to preserve upstream prompt caches. When a session
/// has no sticky binding yet — or its sticky entry fails — remaining eligible
/// pool entries are sampled by weight without replacement.
class StickyPoolRouter {
  StickyPoolRouter({math.Random? random}) : _random = random ?? math.Random();

  final math.Random _random;
  final health = RouteHealth();
  final Map<String, String> _sticky = {};

  /// Returns the currently sticky [PoolEntry.id] for [sessionId], if any.
  String? stickyEntryOf(String sessionId) => _sticky[sessionId];

  void bind(String sessionId, String poolEntryId) {
    if (sessionId.isEmpty || poolEntryId.isEmpty) return;
    _sticky.remove(sessionId);
    if (_sticky.length >= 1024) _sticky.remove(_sticky.keys.first);
    _sticky[sessionId] = poolEntryId;
  }

  void unbind(String sessionId) => _sticky.remove(sessionId);

  void clearAll() => _sticky.clear();

  /// Removes bindings pointing to entries no longer active in [settings].
  void prune(AiGatewaySettings settings) {
    final activeIds = activePool(settings).map((e) => e.id).toSet();
    _sticky.removeWhere((_, entryId) => !activeIds.contains(entryId));
  }

  /// Resolves an ordered attempt sequence for a conversation.
  ///
  /// 1. If [overrideProviderId] and [overrideModelId] are set, that target runs first.
  /// 2. If [allowFallback] is true (or no override is set), eligible pool entries
  ///    follow with the sticky entry first (when [settings.stickyRouting] is on),
  ///    then the remaining entries ordered by weighted sampling without replacement.
  List<ExecutionTarget> orderTargets({
    required AiGatewaySettings settings,
    required List<ApiKeyEntry> Function(String providerId) keysOf,
    String? sessionId,
    String overrideProviderId = '',
    String overrideModelId = '',
    ReasoningEffort? overrideReasoning,
    bool allowFallback = true,
  }) {
    final out = <ExecutionTarget>[];
    final seenPairs = <(String, String)>{};

    final ovProvider = overrideProviderId.trim();
    final ovModel = overrideModelId.trim();
    final hasOverride = ovProvider.isNotEmpty && ovModel.isNotEmpty;

    if (hasOverride) {
      final baseParams = _poolParamsFor(settings, ovProvider, ovModel);
      final target = _resolveOne(
        settings: settings,
        providerId: ovProvider,
        modelId: ovModel,
        keysOf: keysOf,
        params: overrideReasoning == null
            ? baseParams
            : baseParams.copyWith(reasoning: overrideReasoning),
      );
      if (target != null) {
        out.add(target);
        seenPairs.add((ovProvider, ovModel));
      }
      if (!allowFallback) return out;
    }

    final candidates = <({PoolEntry entry, ExecutionTarget target})>[];
    for (final entry in activePool(settings)) {
      if (seenPairs.contains((entry.providerId, entry.modelId))) continue;
      final target = _resolveOne(
        settings: settings,
        providerId: entry.providerId,
        modelId: entry.modelId,
        keysOf: keysOf,
        params: entry.params,
        poolEntryId: entry.id,
      );
      if (target != null) {
        candidates.add((entry: entry, target: target));
      }
    }
    if (candidates.isEmpty) return out;

    final stickyId = (settings.stickyRouting && sessionId != null)
        ? _sticky[sessionId]
        : null;
    if (stickyId != null) {
      final idx = candidates.indexWhere((c) => c.entry.id == stickyId);
      if (idx >= 0) {
        out.add(candidates.removeAt(idx).target);
      }
    }

    // Weighted sampling without replacement for the remaining pool entries.
    final remaining = [...candidates];
    while (remaining.isNotEmpty) {
      final totalWeight =
          remaining.fold<int>(0, (sum, c) => sum + math.max(1, c.entry.weight));
      var roll = _random.nextInt(totalWeight);
      var picked = 0;
      for (var i = 0; i < remaining.length; i++) {
        roll -= math.max(1, remaining[i].entry.weight);
        if (roll < 0) {
          picked = i;
          break;
        }
      }
      out.add(remaining.removeAt(picked).target);
    }

    final cold = out.where(health.cold).toSet();
    return [...out.where((t) => !cold.contains(t)), ...cold];
  }

  /// Resolves the lead target for context window checks (respecting override & sticky).
  ExecutionTarget? leadTarget({
    required AiGatewaySettings settings,
    required List<ApiKeyEntry> Function(String providerId) keysOf,
    String? sessionId,
    String overrideProviderId = '',
    String overrideModelId = '',
    bool allowFallback = true,
  }) {
    final ovProvider = overrideProviderId.trim();
    final ovModel = overrideModelId.trim();
    if (ovProvider.isNotEmpty && ovModel.isNotEmpty) {
      final direct = _resolveOne(
        settings: settings,
        providerId: ovProvider,
        modelId: ovModel,
        keysOf: keysOf,
        params: _poolParamsFor(settings, ovProvider, ovModel),
      );
      if (direct != null || !allowFallback) return direct;
    }

    final active = activePool(settings);
    if (active.isEmpty) return null;

    if (settings.stickyRouting && sessionId != null) {
      final stickyId = _sticky[sessionId];
      if (stickyId != null) {
        final match = active.where((e) => e.id == stickyId).firstOrNull;
        if (match != null) {
          final target = _resolveOne(
            settings: settings,
            providerId: match.providerId,
            modelId: match.modelId,
            keysOf: keysOf,
            params: match.params,
            poolEntryId: match.id,
          );
          if (target != null) return target;
        }
      }
    }

    for (final entry in active) {
      final target = _resolveOne(
        settings: settings,
        providerId: entry.providerId,
        modelId: entry.modelId,
        keysOf: keysOf,
        params: entry.params,
        poolEntryId: entry.id,
      );
      if (target != null) return target;
    }
    return null;
  }

  ModelParams _poolParamsFor(
    AiGatewaySettings settings,
    String providerId,
    String modelId,
  ) {
    for (final e in settings.pool) {
      if (e.enabled && e.providerId == providerId && e.modelId == modelId) {
        return e.params;
      }
    }
    return ModelParams.none;
  }

  ExecutionTarget? _resolveOne({
    required AiGatewaySettings settings,
    required String providerId,
    required String modelId,
    required List<ApiKeyEntry> Function(String providerId) keysOf,
    required ModelParams params,
    String? poolEntryId,
  }) {
    final provider = findProvider(settings, providerId);
    if (provider == null || !provider.enabled) return null;
    final keys = keysOf(providerId)
        .where((k) => k.enabled && k.secret.trim().isNotEmpty)
        .toList();
    if (keys.isEmpty) return null;
    return ExecutionTarget(
      provider: provider,
      modelId: modelId,
      modelEntry: findModel(settings, providerId, modelId),
      keys: List.unmodifiable(keys),
      params: params,
      poolEntryId: poolEntryId,
    );
  }
}

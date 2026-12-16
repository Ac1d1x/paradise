import '../../l10n/x.dart';
import '../ai_config.dart';
import 'content.dart';
import 'errors.dart';
import 'executor.dart';
import 'pool_router.dart';
import 'request_log.dart';
import 'schema.dart';
import 'transport.dart';
import 'wire.dart';

class ProbeResult {
  const ProbeResult({
    required this.ok,
    required this.latencyMs,
    this.replySnippet,
    this.error,
  });

  final bool ok;
  final int latencyMs;
  final String? replySnippet;
  final AiError? error;
}

class AiGateway {
  AiGateway(this._config, {StickyPoolRouter? router})
      : router = router ?? StickyPoolRouter();

  final AiConfig _config;
  final StickyPoolRouter router;

  RequestLog get log => _config.requestLog;

  int contextWindowFor(String providerId, String modelId) =>
      contextWindowOf(_config.settings, providerId, modelId);

  String? stickyEntryOf(String sessionId) => router.stickyEntryOf(sessionId);

  void clearSticky([String? sessionId]) {
    if (sessionId == null) {
      router.clearAll();
    } else {
      router.unbind(sessionId);
    }
  }

  ExecutionTarget? leadTarget({
    String? sessionId,
    String overrideProviderId = '',
    String overrideModelId = '',
    bool allowFallback = true,
  }) =>
      router.leadTarget(
        settings: _config.settings,
        keysOf: _config.usableKeys,
        sessionId: sessionId,
        overrideProviderId: overrideProviderId,
        overrideModelId: overrideModelId,
        allowFallback: allowFallback,
      );

  /// Returns null when at least one runnable target exists, or a localized error message.
  String? unavailableReason({
    String? sessionId,
    String overrideProviderId = '',
    String overrideModelId = '',
    bool allowFallback = true,
  }) {
    final target = leadTarget(
      sessionId: sessionId,
      overrideProviderId: overrideProviderId,
      overrideModelId: overrideModelId,
      allowFallback: allowFallback,
    );
    if (target != null) return null;

    final l = L10n.current;
    final settings = _config.settings;
    final ovP = overrideProviderId.trim();
    final ovM = overrideModelId.trim();
    if (ovP.isNotEmpty && ovM.isNotEmpty && !allowFallback) {
      final p = findProvider(settings, ovP);
      if (p == null) return l.aiErrRouteProviderMissing('$ovP / $ovM');
      if (!p.enabled) return l.aiErrRouteProviderDisabled('${p.name} / $ovM');
      if (!_config.hasUsableKey(p.id)) {
        return l.aiErrRouteNoKey('${p.name} / $ovM');
      }
    }
    if (settings.pool.where((e) => e.enabled).isEmpty) {
      return l.aiSummaryNoNodes;
    }
    for (final entry in settings.pool.where((e) => e.enabled)) {
      final p = findProvider(settings, entry.providerId);
      if (p == null) {
        return l.aiErrRouteProviderMissing(
            '${entry.providerId} / ${entry.modelId}');
      }
      if (!p.enabled) {
        return l.aiErrRouteProviderDisabled('${p.name} / ${entry.modelId}');
      }
      if (!_config.hasUsableKey(p.id)) {
        return l.aiErrRouteNoKey('${p.name} / ${entry.modelId}');
      }
    }
    return l.aiSummaryNoNodes;
  }

  /// Runs a chat pass using sticky weighted pool routing and multi-key HTTP retry.
  Future<ExecutionResult> runPooled({
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required void Function(StreamChunk chunk) onChunk,
    void Function(ExecutionTarget target)? onTarget,
    Future<List<ChatTurn>?> Function(ExecutionTarget target)? onCompact,
    AiCancel? cancel,
    String? sessionId,
    String overrideProviderId = '',
    String overrideModelId = '',
    ReasoningEffort? overrideReasoning,
    bool allowFallback = true,
    String kind = 'chat',
  }) async {
    final settings = _config.settings;
    final targets = router.orderTargets(
      settings: settings,
      keysOf: _config.usableKeys,
      sessionId: sessionId,
      overrideProviderId: overrideProviderId,
      overrideModelId: overrideModelId,
      overrideReasoning: overrideReasoning,
      allowFallback: allowFallback,
    );
    if (targets.isEmpty) {
      final stopped = cancel?.cancelled == true;
      return ExecutionResult(
        error: stopped
            ? AiError(AiErrorKind.aborted, L10n.current.errorAborted)
            : AiError(
                AiErrorKind.badRequest,
                unavailableReason(
                      sessionId: sessionId,
                      overrideProviderId: overrideProviderId,
                      overrideModelId: overrideModelId,
                      allowFallback: allowFallback,
                    ) ??
                    L10n.current.aiSummaryNoNodes,
              ),
      );
    }

    final allAttempts = <AttemptLog>[];
    AiError? lastError;

    for (final target in targets) {
      if (cancel?.cancelled == true) {
        return ExecutionResult(
          error: const AiError(AiErrorKind.aborted, 'Stopped'),
          attempts: List.unmodifiable(allAttempts),
        );
      }
      onTarget?.call(target);
      final result = await executeTarget(
        health: router.health,
        target: target,
        system: system,
        messages: messages,
        tools: tools,
        settings: settings,
        retry: settings.retry,
        onChunk: onChunk,
        onCompact: onCompact == null
            ? null
            : () async {
                final rebuilt = await onCompact(target);
                if (rebuilt != null && rebuilt.isNotEmpty) messages = rebuilt;
                return rebuilt;
              },
        cancel: cancel,
        sessionId: sessionId,
        log: settings.requestLogEnabled ? log : null,
        kind: kind,
        extraSecrets: _config.allSecrets,
      );
      allAttempts.addAll(result.attempts);

      if (result.ok) {
        if (settings.stickyRouting &&
            sessionId != null &&
            target.poolEntryId != null) {
          router.bind(sessionId, target.poolEntryId!);
        }
        return ExecutionResult(
          text: result.text,
          toolCalls: result.toolCalls,
          reasoningParts: result.reasoningParts,
          reasoningBlocks: result.reasoningBlocks,
          finishReason: result.finishReason,
          servedTarget: target,
          attempts: List.unmodifiable(allAttempts),
          emittedOutput: true,
        );
      }

      lastError = result.error;
      if (result.error?.isAborted == true || result.emittedOutput) {
        return ExecutionResult(
          text: result.text,
          toolCalls: result.toolCalls,
          reasoningParts: result.reasoningParts,
          reasoningBlocks: result.reasoningBlocks,
          finishReason: result.finishReason,
          servedTarget: result.servedTarget,
          attempts: List.unmodifiable(allAttempts),
          error: result.error,
          emittedOutput: result.emittedOutput,
        );
      }
      // Target exhausted its key pool + retries -> break stickiness and try next weighted entry.
    }

    return ExecutionResult(
      attempts: List.unmodifiable(allAttempts),
      error:
          lastError ?? const AiError(AiErrorKind.unknown, 'All models failed'),
    );
  }

  /// Runs a direct single-target request (used by compaction, probes, and one-off completions).
  Future<ExecutionResult> runDirect({
    required Provider provider,
    required String modelId,
    List<ApiKeyEntry>? keys,
    ModelParams params = ModelParams.none,
    RetryPolicy? retry,
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    void Function(StreamChunk chunk)? onChunk,
    AiCancel? cancel,
    String? sessionId,
    String kind = 'chat',
  }) {
    final settings = _config.settings;
    final resolvedKeys = keys ?? _config.usableKeys(provider.id);
    final target = ExecutionTarget(
      provider: provider,
      modelId: modelId,
      modelEntry: findModel(settings, provider.id, modelId),
      keys: resolvedKeys,
      params: params,
    );
    return executeTarget(
      health: router.health,
      target: target,
      system: system,
      messages: messages,
      tools: tools,
      settings: settings,
      retry: retry ?? settings.retry,
      onChunk: onChunk ?? (_) {},
      cancel: cancel,
      sessionId: sessionId,
      log: settings.requestLogEnabled ? log : null,
      kind: kind,
      extraSecrets: _config.allSecrets,
    );
  }

  /// One-shot text completion (used by AI editor helper).
  Future<String> complete({
    required String system,
    required List<ChatTurn> messages,
    Provider? provider,
    String? modelId,
    String? draftKey,
    AiCancel? cancel,
  }) async {
    if (provider != null) {
      final secret = draftKey?.trim() ?? '';
      final keys = secret.isNotEmpty
          ? [ApiKeyEntry(id: 'draft', secret: secret)]
          : _config.usableKeys(provider.id);
      final model = modelId?.trim().isNotEmpty == true
          ? modelId!.trim()
          : (provider.models.firstOrNull?.id ?? '');
      if (keys.isEmpty) {
        throw AiError(AiErrorKind.auth, L10n.current.provNoKeyFirst);
      }
      if (model.isEmpty) {
        throw AiError(AiErrorKind.badRequest, L10n.current.aiSummaryNoNodes);
      }
      final res = await runDirect(
        provider: provider,
        modelId: model,
        keys: keys,
        system: system,
        messages: messages,
        cancel: cancel,
        kind: 'editor',
      );
      if (res.error != null) throw res.error!;
      return res.text.trim();
    }

    // Try the configured pool first; if empty, fall back to the first enabled provider with a key.
    final pooled = await runPooled(
      system: system,
      messages: messages,
      onChunk: (_) {},
      cancel: cancel,
      kind: 'editor',
    );
    if (pooled.ok) return pooled.text.trim();

    if (activePool(_config.settings).isEmpty) {
      for (final p in _config.settings.providers) {
        if (!p.enabled || !_config.hasUsableKey(p.id)) continue;
        final m = p.models.firstOrNull?.id ??
            (p.protocol == ApiProtocol.anthropic ? '' : 'gpt-4o-mini');
        if (m.isEmpty) continue;
        final res = await runDirect(
          provider: p,
          modelId: m,
          system: system,
          messages: messages,
          cancel: cancel,
          kind: 'editor',
        );
        if (res.ok) return res.text.trim();
        throw res.error!;
      }
    }
    throw pooled.error!;
  }

  /// Tests connectivity for a provider or a specific key (no retries).
  Future<ProbeResult> probe(
    Provider provider, {
    String? keyId,
    String? draftKey,
    String? modelId,
    AiCancel? cancel,
  }) async {
    final clock = Stopwatch()..start();
    final keys = _resolveKeys(provider, keyId: keyId, draftKey: draftKey);
    final selected = modelId?.trim().isNotEmpty == true
        ? modelId!.trim()
        : (provider.models.firstOrNull?.id ?? '');
    if (cancel?.cancelled == true) {
      return ProbeResult(
        ok: false,
        latencyMs: clock.elapsedMilliseconds,
        error: AiError(AiErrorKind.aborted, L10n.current.errorAborted),
      );
    }
    if (keys.isEmpty) {
      return ProbeResult(
        ok: false,
        latencyMs: clock.elapsedMilliseconds,
        error: AiError(AiErrorKind.auth, L10n.current.provNoKeyFirst),
      );
    }
    if (selected.isEmpty) {
      return ProbeResult(
        ok: false,
        latencyMs: clock.elapsedMilliseconds,
        error: AiError(AiErrorKind.badRequest, L10n.current.aiSummaryNoNodes),
      );
    }
    final res = await runDirect(
      provider: provider,
      modelId: selected,
      keys: keys,
      retry: const RetryPolicy(maxRetries: 0, retryIntervalMs: 0),
      system: '',
      messages: const [
        ChatTurn('user', [TextPart('Reply with OK.')]),
      ],
      cancel: cancel,
      kind: 'probe',
    );
    if (res.ok) {
      final safe = redactSecrets(
        res.text.trim(),
        [..._config.allSecrets, ...keys.map((k) => k.secret)],
      );
      return ProbeResult(
        ok: true,
        latencyMs: clock.elapsedMilliseconds,
        replySnippet: String.fromCharCodes(safe.runes.take(120)),
      );
    }
    return ProbeResult(
      ok: false,
      latencyMs: clock.elapsedMilliseconds,
      error: res.error,
    );
  }

  Future<ModelListResult> listModels(
    Provider provider, {
    String? keyId,
    String? draftKey,
    AiCancel? cancel,
  }) {
    final keys = _resolveKeys(provider, keyId: keyId, draftKey: draftKey);
    final key = keys.firstOrNull;
    final settings = _config.settings;
    return fetchProviderModels(
      provider,
      key?.secret ?? '',
      settings: settings,
      cancel: cancel,
      timeout: settings.timeout.merge(provider.timeout),
      secrets: [..._config.allSecrets, if (key != null) key.secret],
    );
  }

  List<ApiKeyEntry> _resolveKeys(
    Provider provider, {
    String? keyId,
    String? draftKey,
  }) {
    if (draftKey != null) {
      final secret = draftKey.trim();
      return secret.isEmpty
          ? const []
          : [ApiKeyEntry(id: 'draft', secret: secret)];
    }
    if (keyId != null) {
      final entry =
          _config.keysOf(provider.id).where((k) => k.id == keyId).firstOrNull;
      return entry == null || entry.secret.isEmpty ? const [] : [entry];
    }
    return _config.usableKeys(provider.id);
  }

  /// Tracks auxiliary media requests (image generation, TTS) in [RequestLog].
  Future<T> trackRequest<T>({
    required String kind,
    required HttpEndpoint provider,
    required String model,
    String keyLabel = '',
    String secret = '',
    AiCancel? cancel,
    required Future<T> Function() request,
  }) async {
    final at = DateTime.now();
    final clock = Stopwatch()..start();
    final allSecrets = [..._config.allSecrets, secret];
    AiError? error;
    try {
      if (cancel?.cancelled == true) {
        throw AiError(AiErrorKind.aborted, L10n.current.errorAborted);
      }
      final result = await request();
      if (cancel?.cancelled == true) {
        throw AiError(AiErrorKind.aborted, L10n.current.errorAborted);
      }
      return result;
    } catch (cause) {
      final failure = cancel?.cancelled == true
          ? AiError(AiErrorKind.aborted, L10n.current.errorAborted)
          : toAiError(cause).redacted(allSecrets);
      error = failure;
      throw failure;
    } finally {
      if (_config.settings.requestLogEnabled) {
        log.add(
          RequestLogEntry(
            at: at,
            kind: kind,
            providerName: provider.name,
            model: model,
            keyLabel: keyLabel,
            protocol: protocolWire(provider.protocol),
            outcome:
                error == null ? 'ok' : (error.isAborted ? 'stopped' : 'error'),
            status: error?.status ?? 0,
            errorKind: error?.kind,
            message: error?.message ?? '',
            totalMs: clock.elapsedMilliseconds,
          ),
          secrets: allSecrets,
        );
      }
    }
  }
}

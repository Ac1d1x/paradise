import '../../l10n/x.dart';
import '../ai_config.dart';
import 'adapter.dart';
import 'chain.dart';
import 'content.dart';
import 'errors.dart';
import 'fetcher.dart';
import 'health.dart';
import 'provider_model.dart';
import 'request_log.dart';
import 'router.dart';
import 'tool_wire.dart';

class AiGateway {
  AiGateway(this._config);

  final AiConfig _config;

  HealthBook get health => _config.health;
  RequestLog get log => _config.requestLog;
  int contextWindowFor(ChainNode node) =>
      contextWindowOf(_config.settings, node);

  RoutePlan plan({List<ChainNode>? nodes}) => Router(health).plan(
        settings: _config.settings,
        keysOf: (providerId) =>
            _config.usableKeys(providerId).map(_resolve).toList(),
        nodes: nodes,
      );

  RoutePlan planForEditor() {
    final configured = plan();
    if (configured.runnable) return configured;
    final fallback = plan(
        nodes: [
      for (final provider in _config.settings.providers)
        if (provider.enabled && _config.hasUsableKey(provider.id))
          ChainNode(
              id: 'editor_${provider.id}',
              providerId: provider.id,
              modelId: provider.models.firstOrNull?.id ??
                  _defaultEditorModel(provider)),
    ].where((node) => node.modelId.isNotEmpty).toList());
    return fallback.runnable ? fallback : configured;
  }

  String _defaultEditorModel(Provider provider) => switch (provider.kind) {
        ProviderKind.openaiChat ||
        ProviderKind.openaiResponses =>
          'gpt-4o-mini',
        _ => '',
      };

  String unavailableMessage(RoutePlan? plan) {
    final labels = L10n.current;
    if (plan == null || plan.skipped.isEmpty) return labels.aiSummaryNoNodes;
    return plan.skipped
        .map((skipped) => skipMessage(skipped))
        .toSet()
        .join('\n');
  }

  String skipMessage(SkippedTarget skipped) {
    final labels = L10n.current;
    final provider = _config.providerOf(skipped.node.providerId);
    final name = redactSecrets(
        '${provider?.name ?? skipped.node.providerId} / ${skipped.node.modelId}',
        _config.allSecrets);
    return switch (skipped.reason) {
      SkipReason.providerMissing => labels.aiErrRouteProviderMissing(name),
      SkipReason.providerDisabled => labels.aiErrRouteProviderDisabled(name),
      SkipReason.noKey => labels.aiErrRouteNoKey(name),
      SkipReason.cooling => labels.aiErrRouteCooling(name),
    };
  }

  Future<ChainOutcome> run({
    required RoutePlan plan,
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required ChainOptions options,
    String kind = 'chat',
  }) async {
    for (final skipped in plan.skipped) {
      if (options.cancel?.cancelled ?? false) break;
      options.onEvent?.call(ChainEvent(ChainEventKind.skipped,
          node: skipped.node,
          skipReason: skipped.reason,
          coolingLeft: skipped.coolingLeft,
          message: skipMessage(skipped)));
    }
    if (!plan.runnable) {
      final stopped = options.cancel?.cancelled ?? false;
      return ChainOutcome(
          text: '',
          reasoningBlocks: const [],
          servedBy: null,
          reports: const [],
          error: stopped
              ? AiError(AiErrorKind.aborted, L10n.current.errorAborted)
              : AiError(AiErrorKind.badRequest, unavailableMessage(plan)));
    }
    final compact = options.onCompact;
    var compacted = false;
    return runChain(
      targets: plan.targets,
      system: system,
      messages: messages,
      tools: tools,
      options: compact == null ? options : ChainOptions(
        onChunk: options.onChunk,
        onEvent: options.onEvent,
        cancel: options.cancel,
        retryPolicy: options.retryPolicy,
        sessionId: options.sessionId,
        onCompact: () {
          if (compacted) throw const AiError(AiErrorKind.contextOverflow, '');
          compacted = true;
          return compact();
        },
      ),
      settings: _config.settings,
      health: health,
      log: _config.settings.requestLogEnabled ? log : null,
      kind: kind,
    );
  }

  Future<String> complete({
    Provider? provider,
    String? key,
    String? model,
    RoutePlan? plan,
    required String system,
    required List<ChatTurn> messages,
    AiCancel? cancel,
  }) async {
    final AiError? failure;
    final ChainOutcome outcome;
    if (provider == null) {
      outcome = await run(
          plan: plan ?? planForEditor(),
          system: system,
          messages: messages,
          options: ChainOptions(onChunk: (_) {}, cancel: cancel));
      failure = outcome.error;
    } else {
      final secret = key?.trim() ?? '';
      final modelId = model?.trim() ?? provider.models.firstOrNull?.id ?? '';
      if (secret.isEmpty)
        throw AiError(AiErrorKind.auth, L10n.current.provNoKeyFirst);
      if (modelId.isEmpty)
        throw AiError(AiErrorKind.badRequest, L10n.current.aiSummaryNoNodes);
      outcome = await _runDirect(
          provider, [ResolvedKey(id: 'draft', label: '', secret: secret)],
          model: modelId, system: system, messages: messages, cancel: cancel);
      failure = outcome.error;
    }
    if (failure != null) throw failure;
    return outcome.text.trim();
  }

  Future<ProbeResult> probe(Provider provider,
      {String? keyId,
      String? model,
      ChainNode? node,
      String? draftKey,
      AiCancel? cancel}) async {
    final timer = Stopwatch()..start();
    final keys = _keys(provider, keyId: keyId, draftKey: draftKey);
    final selected = node?.modelId ?? model?.trim() ?? provider.models.firstOrNull?.id ?? '';
    AiError? error;
    String? snippet;
    if (cancel?.cancelled ?? false) {
      error = AiError(AiErrorKind.aborted, L10n.current.errorAborted);
    } else if (keys.isEmpty) {
      error = AiError(AiErrorKind.auth, L10n.current.provNoKeyFirst);
    } else if (selected.isEmpty) {
      error = AiError(AiErrorKind.badRequest, L10n.current.aiSummaryNoNodes);
    } else {
      final outcome = await _runDirect(provider, keys,
          model: selected,
          node: node,
          system: '',
          cancel: cancel,
          messages: const [
            ChatTurn('user', [TextPart('Reply with OK.')])
          ],
          kind: 'probe',
          configured: draftKey == null);
      error = outcome.error;
      if (error == null) {
        final safe = redactSecrets(outcome.text.trim(),
            [..._config.allSecrets, ...keys.map((key) => key.secret)]);
        snippet = String.fromCharCodes(safe.runes.take(120));
      }
    }
    return ProbeResult(
        ok: error == null,
        latencyMs: timer.elapsedMilliseconds,
        replySnippet: snippet,
        error: error);
  }

  Future<ChainOutcome> _runDirect(
    Provider provider,
    List<ResolvedKey> keys, {
    required String model,
    required String system,
    required List<ChatTurn> messages,
    ChainNode? node,
    AiCancel? cancel,
    String kind = 'chat',
    bool configured = false,
  }) {
    final settings = _config.settings;
    final target = node ?? ChainNode(id: kind, providerId: provider.id, modelId: model);
    return runChain(
      targets: [
        ResolvedTarget(
          node: target.copyWith(retries: 0),
          provider: provider,
          keys: keys,
          params: target.params,
          net: settings.net.merge(provider.net).merge(target.net),
        )
      ],
      system: system,
      messages: messages,
      options: ChainOptions(onChunk: (_) {}, cancel: cancel),
      settings: settings,
      health: configured ? health : null,
      bypassCooldown: true,
      log: settings.requestLogEnabled ? log : null,
      kind: kind,
    );
  }

  Future<ModelListResult> listModels(Provider provider,
      {String? keyId, String? draftKey, AiCancel? cancel}) {
    final keys = _keys(provider, keyId: keyId, draftKey: draftKey);
    final key = draftKey != null ||
            keyId != null ||
            !_config.settings.cooldownEnabled
        ? keys.firstOrNull
        : keys
                .where((key) => health.keyCooling(provider.id, key.id) == null)
                .firstOrNull ??
            keys.firstOrNull;
    final settings = _config.settings;
    return fetchProviderModels(provider, key?.secret ?? '',
        settings: settings,
        cancel: cancel,
        net: settings.net.merge(provider.net),
        secrets: [..._config.allSecrets, if (key != null) key.secret]);
  }

  ResolvedKey _resolve(KeyEntry entry) =>
      ResolvedKey(id: entry.id, label: entry.label, secret: entry.secret);

  List<ResolvedKey> _keys(Provider provider,
      {String? keyId, String? draftKey}) {
    if (draftKey != null) {
      final secret = draftKey.trim();
      return secret.isEmpty
          ? const []
          : [ResolvedKey(id: 'draft', label: '', secret: secret)];
    }
    if (keyId != null) {
      final entry = _config
          .keysOf(provider.id)
          .where((entry) => entry.id == keyId)
          .firstOrNull;
      return entry == null || entry.secret.isEmpty
          ? const []
          : [_resolve(entry)];
    }
    return _config.usableKeys(provider.id).map(_resolve).toList();
  }

  Future<Result> trackRequest<Result>({
    required String kind,
    required Provider provider,
    required String model,
    String keyLabel = '',
    String secret = '',
    AiCancel? cancel,
    required Future<Result> Function() request,
  }) async {
    final at = DateTime.now();
    final timer = Stopwatch()..start();
    final requestSecrets = [..._config.allSecrets, secret];
    AiError? error;
    try {
      if (cancel?.cancelled ?? false)
        throw AiError(AiErrorKind.aborted, L10n.current.errorAborted);
      final result = await request();
      if (cancel?.cancelled ?? false)
        throw AiError(AiErrorKind.aborted, L10n.current.errorAborted);
      return result;
    } catch (cause) {
      final failure = (cancel?.cancelled ?? false)
          ? AiError(AiErrorKind.aborted, L10n.current.errorAborted)
          : toAiError(cause).redacted(requestSecrets);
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
              protocol: kindWire(provider.kind),
              outcome: error == null
                  ? 'ok'
                  : error.kind == AiErrorKind.aborted
                      ? 'stopped'
                      : 'error',
              status: error?.status ?? 0,
              errorKind: error?.kind,
              message: error?.message ?? '',
              totalMs: timer.elapsedMilliseconds,
            ),
            secrets: requestSecrets);
      }
    }
  }
}

class ProbeResult {
  const ProbeResult(
      {required this.ok,
      required this.latencyMs,
      this.replySnippet,
      this.error});

  final bool ok;
  final int latencyMs;
  final String? replySnippet;
  final AiError? error;
}

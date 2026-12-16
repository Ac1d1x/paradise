import 'dart:async';
import 'dart:math' as math;

import '../../l10n/x.dart';
import 'content.dart';
import 'errors.dart';
import 'protocols.dart';
import 'request_log.dart';
import 'schema.dart';
import 'wire.dart';

ChatTurn _textOnly(ChatTurn turn) {
  if (!turn.content.any((part) => part is ImagePart)) return turn;
  final content = turn.content.where((part) => part is! ImagePart).toList();
  if (content.isEmpty) content.add(const TextPart('[Image]'));
  return ChatTurn(turn.role, content, sourceId: turn.sourceId);
}

/// Ephemeral health is owned by the gateway. Keep the configured order as
/// the tie-breaker and retain cold candidates for last-resort recovery.
class RouteHealth {
  RouteHealth({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  final _until = <Object, DateTime>{};

  Object _node(ExecutionTarget t) =>
      (t.provider.id, t.provider.baseUrl, t.modelId);
  Object _credential(ExecutionTarget t, ApiKeyEntry k) =>
      (t.provider.id, t.provider.baseUrl, k.id, k.secret);

  bool _cold(Object id) => _until[id]?.isAfter(_now()) ?? false;
  bool cold(ExecutionTarget t) =>
      _cold(_node(t)) || t.keys.every((k) => _cold(_credential(t, k)));

  List<ApiKeyEntry> order(ExecutionTarget target, List<ApiKeyEntry> keys) {
    final cold = keys.where((k) => _cold(_credential(target, k))).toSet();
    return [...keys.where((k) => !cold.contains(k)), ...cold];
  }

  void record(ExecutionTarget t, ApiKeyEntry k, AiError? error) {
    final node = _node(t);
    final credential = _credential(t, k);
    if (error == null) {
      _until.remove(node);
      _until.remove(credential);
      return;
    }
    final seconds = switch (error.kind) {
      AiErrorKind.auth || AiErrorKind.quota => 120,
      AiErrorKind.rate => (error.retryAfter?.inSeconds ?? 30).clamp(1, 300),
      AiErrorKind.timeout || AiErrorKind.network || AiErrorKind.server => 20,
      _ => 0,
    };
    if (seconds == 0) return;
    final id =
        error.isKeyFatal || error.kind == AiErrorKind.rate ? credential : node;
    _until.remove(id);
    if (_until.length >= 1024) _until.remove(_until.keys.first);
    _until[id] = _now().add(Duration(seconds: seconds));
  }
}

/// One resolved execution target (provider + model + key pool + params).
class ExecutionTarget {
  const ExecutionTarget({
    required this.provider,
    required this.modelId,
    this.modelEntry,
    required this.keys,
    this.params = ModelParams.none,
    this.poolEntryId,
  });

  final Provider provider;
  final String modelId;
  final ModelEntry? modelEntry;
  final List<ApiKeyEntry> keys;
  final ModelParams params;
  final String? poolEntryId;

  ApiProtocol get protocol => resolveProtocol(provider, modelEntry);
}

class AttemptLog {
  const AttemptLog({
    required this.providerId,
    required this.modelId,
    required this.keyLabel,
    required this.round,
    required this.ok,
    this.error,
    this.ttftMs,
    this.totalMs = 0,
    this.usage,
  });

  final String providerId;
  final String modelId;
  final String keyLabel;
  final int round;
  final bool ok;
  final AiError? error;
  final int? ttftMs;
  final int totalMs;
  final TokenUsage? usage;
}

class ExecutionResult {
  const ExecutionResult({
    this.text = '',
    this.toolCalls = const [],
    this.reasoningParts = const [],
    this.reasoningBlocks = const [],
    this.finishReason,
    this.servedTarget,
    this.attempts = const [],
    this.error,
    this.emittedOutput = false,
  });

  final String text;
  final List<ToolCallPart> toolCalls;
  final List<ReasoningPart> reasoningParts;
  final List<({String text, int ms})> reasoningBlocks;
  final String? finishReason;
  final ExecutionTarget? servedTarget;
  final List<AttemptLog> attempts;
  final AiError? error;

  /// True once at least one visible token or tool call was streamed to caller.
  final bool emittedOutput;

  bool get ok => error == null;
}

const _stopped = AiError(AiErrorKind.aborted, 'Stopped');
const _maxRetryAfter = Duration(seconds: 30);

Future<bool> _sleep(Duration wait, AiCancel? cancel) async {
  if (cancel?.cancelled == true) return false;
  if (wait <= Duration.zero) return true;
  final done = Completer<void>();
  final timer = Timer(wait, () {
    if (!done.isCompleted) done.complete();
  });
  void onAbort() {
    timer.cancel();
    if (!done.isCompleted) done.complete();
  }

  cancel?.addListener(onAbort);
  try {
    await done.future;
    return cancel?.cancelled != true;
  } finally {
    cancel?.removeListener(onAbort);
  }
}

class _ReasoningSlot {
  final text = StringBuffer();
  String? signature;
  String? encrypted;
  String? itemId;
  String? redacted;

  ReasoningPart? build(
      ApiProtocol protocol, String providerId, String modelId) {
    final content = text.toString();
    if (content.trim().isEmpty &&
        signature == null &&
        encrypted == null &&
        redacted == null) {
      return null;
    }
    return ReasoningPart(
      content,
      signature: signature,
      encrypted: encrypted,
      itemId: itemId,
      redacted: redacted,
      protocol: protocol,
      sourceProvider: providerId,
      sourceModel: modelId,
    );
  }
}

/// Executes a single target across its ordered multi-key pool with HTTP retries:
/// - Key 1 fails -> immediately try Key 2 -> ... -> Key N.
/// - All keys fail with retryable errors -> wait [retry.retryIntervalMs] (or Retry-After)
///   and restart from Key 1 for up to [retry.maxRetries] extra rounds.
/// - Mid-stream failure after visible output never retries or switches.
Future<ExecutionResult> executeTarget({
  RouteHealth? health,
  required ExecutionTarget target,
  required String system,
  required List<ChatTurn> messages,
  List<ToolSpec> tools = const [],
  required AiGatewaySettings settings,
  required RetryPolicy retry,
  required void Function(StreamChunk chunk) onChunk,
  Future<List<ChatTurn>?> Function()? onCompact,
  AiCancel? cancel,
  String? sessionId,
  RequestLog? log,
  String kind = 'chat',
  Iterable<String> extraSecrets = const [],
}) async {
  final available = target.keys
      .where((k) => k.enabled && k.secret.trim().isNotEmpty)
      .toList();
  final keys = health?.order(target, available) ?? available;
  final secrets = [
    ...extraSecrets,
    for (final k in keys) k.secret,
  ];
  final attempts = <AttemptLog>[];

  if (cancel?.cancelled == true) {
    return ExecutionResult(error: _stopped, attempts: attempts);
  }
  if (keys.isEmpty) {
    return ExecutionResult(
      error: AiError(
        AiErrorKind.auth,
        L10n.current.aiErrRouteNoKey(target.provider.name),
      ),
      attempts: attempts,
    );
  }

  final maxRounds = retry.maxRetries + 1;
  var compactedOnce = false;
  AiError? lastError;

  for (var round = 1; round <= maxRounds; round++) {
    if (cancel?.cancelled == true) {
      return ExecutionResult(error: _stopped, attempts: attempts);
    }

    var allKeyFatal = true;
    Duration? longestRetryAfter;

    for (var keyIdx = 0; keyIdx < keys.length;) {
      if (cancel?.cancelled == true) {
        return ExecutionResult(error: _stopped, attempts: attempts);
      }
      final key = keys[keyIdx];
      final keyLabel = redactSecrets(
        key.label.isEmpty ? '#${keyIdx + 1}' : key.label,
        secrets,
      );

      final outcome = await _tryOnce(
        target: target,
        key: key,
        keyLabel: keyLabel,
        round: round,
        system: system,
        messages: messages,
        tools: tools,
        settings: settings,
        onChunk: onChunk,
        cancel: cancel,
        sessionId: sessionId,
        log: log,
        kind: kind,
        secrets: secrets,
      );
      attempts.add(outcome.attempt);
      health?.record(target, key, outcome.result.error);

      if (outcome.result.ok) {
        return ExecutionResult(
          text: outcome.result.text,
          toolCalls: outcome.result.toolCalls,
          reasoningParts: outcome.result.reasoningParts,
          reasoningBlocks: outcome.result.reasoningBlocks,
          finishReason: outcome.result.finishReason,
          servedTarget: target,
          attempts: List.unmodifiable(attempts),
          emittedOutput: true,
        );
      }

      final err = outcome.result.error!;
      lastError = err;

      // Aborted or failed after visible text already streamed: stop immediately.
      if (err.isAborted || outcome.result.emittedOutput) {
        return ExecutionResult(
          text: outcome.result.text,
          toolCalls: outcome.result.toolCalls,
          reasoningParts: outcome.result.reasoningParts,
          reasoningBlocks: outcome.result.reasoningBlocks,
          finishReason: outcome.result.finishReason,
          servedTarget: outcome.result.emittedOutput ? target : null,
          attempts: List.unmodifiable(attempts),
          error: err,
          emittedOutput: outcome.result.emittedOutput,
        );
      }

      // Context overflow: compact once and retry immediately on the same key.
      if (err.isOverflow && onCompact != null && !compactedOnce) {
        compactedOnce = true;
        try {
          final rebuilt = await onCompact();
          if (cancel?.cancelled == true) {
            return ExecutionResult(error: _stopped, attempts: attempts);
          }
          if (rebuilt != null && rebuilt.isNotEmpty) {
            messages = rebuilt;
            continue;
          }
        } catch (cause) {
          final compactErr = toAiError(cause).redacted(secrets);
          if (compactErr.isAborted) {
            return ExecutionResult(error: _stopped, attempts: attempts);
          }
        }
      }

      // Malformed request or model not found: rotating keys cannot fix it.
      if (err.isRequestFatal || err.isOverflow) {
        return ExecutionResult(
          attempts: List.unmodifiable(attempts),
          error: err,
        );
      }

      if (!err.isKeyFatal) {
        allKeyFatal = false;
      }

      if (err.retryAfter != null && !err.retryAfter!.isNegative) {
        if (longestRetryAfter == null || err.retryAfter! > longestRetryAfter) {
          longestRetryAfter = err.retryAfter;
        }
      }
      keyIdx++;
    }

    // All keys failed with auth/quota in this round: waiting and re-running won't help.
    if (allKeyFatal) break;

    if (round < maxRounds) {
      var wait = Duration(milliseconds: retry.retryIntervalMs);
      if (retry.respectRetryAfter && longestRetryAfter != null) {
        final clamped = longestRetryAfter > _maxRetryAfter
            ? _maxRetryAfter
            : longestRetryAfter;
        if (clamped > wait) wait = clamped;
      }
      if (!await _sleep(wait, cancel)) {
        return ExecutionResult(
          error: _stopped,
          attempts: List.unmodifiable(attempts),
        );
      }
    }
  }

  return ExecutionResult(
    attempts: List.unmodifiable(attempts),
    error: lastError ?? const AiError(AiErrorKind.unknown, 'Request failed'),
  );
}

Future<({ExecutionResult result, AttemptLog attempt})> _tryOnce({
  required ExecutionTarget target,
  required ApiKeyEntry key,
  required String keyLabel,
  required int round,
  required String system,
  required List<ChatTurn> messages,
  required List<ToolSpec> tools,
  required AiGatewaySettings settings,
  required void Function(StreamChunk chunk) onChunk,
  required AiCancel? cancel,
  required String? sessionId,
  required RequestLog? log,
  required String kind,
  required List<String> secrets,
}) async {
  final clock = Stopwatch()..start();
  final text = StringBuffer();
  final calls = <ToolCallPart>[];
  final blocks = <({String text, int ms})>[];
  final reasoningMap = <int, _ReasoningSlot>{};
  final pendingReasoning = StringBuffer();
  final reasoningClock = Stopwatch();
  String? finishReason;
  TokenUsage usage = const TokenUsage();
  int? ttftMs;
  AiError? error;

  void sealReasoning() {
    if (pendingReasoning.isEmpty) return;
    reasoningClock.stop();
    blocks.add((
      text: pendingReasoning.toString(),
      ms: reasoningClock.elapsedMilliseconds,
    ));
    pendingReasoning.clear();
    reasoningClock.reset();
  }

  final protocol = target.protocol;
  final timeout = settings.timeout.merge(target.provider.timeout);
  final vision = capsOf(settings, target.provider.id, target.modelId).vision;

  try {
    final client = protocolClientFor(protocol);
    final req = ModelRequest(
      provider: target.provider,
      key: key,
      modelId: target.modelId,
      modelEntry: target.modelEntry,
      system: system,
      messages:
          vision ? messages : [for (final turn in messages) _textOnly(turn)],
      tools: tools,
      temperature: settings.defaultTemperature,
      maxOutput: settings.defaultMaxOutput,
      params: target.params,
      timeout: timeout,
      cancel: cancel,
      settings: settings,
      sessionId: sessionId,
      supportsVision: vision,
    );

    await for (final chunk in client.stream(req)) {
      if (cancel?.cancelled == true) throw _stopped;
      if (chunk.isUsage) {
        usage = usage.merge(chunk.usage!);
        continue;
      }
      if (chunk.isFinish) {
        finishReason = chunk.finishReason;
        onChunk(chunk);
        continue;
      }
      if (chunk.isReasoning) {
        final slot =
            reasoningMap.putIfAbsent(chunk.reasoningIndex, _ReasoningSlot.new);
        slot.text.write(chunk.delta);
        slot.signature = chunk.signature ?? slot.signature;
        slot.encrypted = chunk.encrypted ?? slot.encrypted;
        slot.itemId = chunk.itemId ?? slot.itemId;
        slot.redacted = chunk.redacted ?? slot.redacted;
        if (chunk.delta.isNotEmpty) {
          reasoningClock.start();
          pendingReasoning.write(chunk.delta);
        }
      } else {
        if (chunk.delta.isEmpty && chunk.call == null) continue;
        sealReasoning();
        ttftMs ??= clock.elapsedMilliseconds;
        text.write(chunk.delta);
        if (chunk.call != null) calls.add(chunk.call!);
      }
      onChunk(chunk);
      if (cancel?.cancelled == true) throw _stopped;
    }

    if (ttftMs == null) {
      error = AiError(AiErrorKind.empty, L10n.current.errorEmpty);
    }
  } catch (cause) {
    error = cancel?.cancelled == true
        ? _stopped
        : toAiError(cause).redacted(secrets);
  }

  clock.stop();
  if (ttftMs != null) sealReasoning();

  final sortedKeys = reasoningMap.keys.toList()..sort();
  final reasoningParts = [
    for (final k in sortedKeys)
      if (reasoningMap[k]!.build(protocol, target.provider.id, target.modelId)
          case final part?)
        part,
  ];

  final attempt = AttemptLog(
    providerId: target.provider.id,
    modelId: target.modelId,
    keyLabel: keyLabel,
    round: round,
    ok: error == null,
    error: error,
    ttftMs: ttftMs,
    totalMs: clock.elapsedMilliseconds,
    usage: usage.isEmpty ? null : usage,
  );

  if (settings.requestLogEnabled && log != null) {
    log.add(
      RequestLogEntry(
        at: DateTime.now(),
        kind: kind,
        providerName: target.provider.name,
        model: target.modelId,
        keyLabel: key.label,
        protocol: protocolWire(protocol),
        outcome: error == null ? 'ok' : (error.isAborted ? 'stopped' : 'error'),
        status: error?.status ?? 0,
        errorKind: error?.kind,
        message: error?.message ?? '',
        ttftMs: ttftMs ?? 0,
        totalMs: math.max(0, clock.elapsedMilliseconds),
        round: round,
        inputTokens: usage.inputTokens,
        outputTokens: usage.outputTokens,
        cacheReadTokens: usage.cacheReadTokens,
        cacheWriteTokens: usage.cacheWriteTokens,
      ),
      secrets: secrets,
    );
  }

  return (
    attempt: attempt,
    result: ExecutionResult(
      text: text.toString(),
      toolCalls: List.unmodifiable(calls),
      reasoningParts: List.unmodifiable(reasoningParts),
      reasoningBlocks: List.unmodifiable(blocks),
      finishReason: finishReason,
      servedTarget: ttftMs != null ? target : null,
      error: error,
      // Reasoning is already visible to the user. A fallback after it would
      // join two model attempts into one reply and leave an orphaned trace.
      emittedOutput: ttftMs != null || reasoningMap.isNotEmpty,
    ),
  );
}

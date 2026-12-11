import 'dart:async';
import 'dart:math';

import '../../l10n/errors.dart';
import '../../l10n/x.dart';
import 'adapter.dart';
import 'adapters.dart';
import 'content.dart';
import 'errors.dart';
import 'health.dart';
import 'provider_model.dart';
import 'request_log.dart';
import 'router.dart';
import 'tool_wire.dart';

class AttemptReport {
  const AttemptReport({required this.node, required this.ok, required this.attempts, this.error, this.keyLabel, this.ttftMs, this.totalMs = 0, this.usage});

  final ChainNode node;
  final bool ok;
  final int attempts;
  final AiError? error;
  final String? keyLabel;
  final int? ttftMs;
  final int totalMs;
  final TokenUsage? usage;
}

enum ChainEventKind { node, degraded, failed, skipped, keyRotated, cooling }

class ChainEvent {
  const ChainEvent(this.kind, {this.node, this.message, this.skipReason, this.coolingLeft, this.keyLabel, this.probeInFlight = false});

  final ChainEventKind kind;
  final ChainNode? node;
  final String? message;
  final SkipReason? skipReason;
  final Duration? coolingLeft;
  final String? keyLabel;
  final bool probeInFlight;
}

class ChainOutcome {
  const ChainOutcome({required this.text, required this.reasoningBlocks, required this.servedBy, required this.reports,
    List<AttemptReport>? attemptDetails, this.error, this.toolCalls = const [], this.reasoningParts = const [],
    this.finishReason})
      : attemptDetails = attemptDetails ?? reports;

  final List<ToolCallPart> toolCalls;
  final List<ReasoningPart> reasoningParts;
  final String? finishReason;
  final String text;
  final List<({String text, int ms})> reasoningBlocks;
  final ChainNode? servedBy;
  final List<AttemptReport> reports;

  /// Includes overflows handled by compaction, which legacy reports omit.
  final List<AttemptReport> attemptDetails;
  final AiError? error;
}

class ChainOptions {
  const ChainOptions({required this.onChunk, this.onEvent, this.onCompact, this.cancel, this.retryPolicy = const RetryPolicy(), this.sessionId});

  final void Function(StreamChunk chunk) onChunk;
  final void Function(ChainEvent event)? onEvent;
  final Future<void> Function()? onCompact;
  final AiCancel? cancel;
  final RetryPolicy retryPolicy;

  /// Stable id of the conversation this run belongs to, sent as the provider
  /// session header when one is configured.
  final String? sessionId;
}

class RetryPolicy {
  const RetryPolicy({this.backoffMs = const [1000, 2000, 4000], this.jitter = true});

  final List<int> backoffMs;
  final bool jitter;

  Duration _wait(int retry, Duration? retryAfter) {
    if (retryAfter != null) {
      return Duration(microseconds: retryAfter.inMicroseconds.clamp(0, 30 * Duration.microsecondsPerSecond));
    }
    if (backoffMs.isEmpty) return Duration.zero;
    final base = backoffMs[min(retry, backoffMs.length - 1)].clamp(0, 40000);
    final delay = jitter ? (base * (0.75 + 0.5 * _random.nextDouble())).round() : base;
    return Duration(milliseconds: min(delay, 30000));
  }
}

const _maxAttempts = 12;
const _maxRateWait = Duration(seconds: 5);
const _stopped = AiError(AiErrorKind.aborted, '');
final _random = Random();

Future<bool> _delay(Duration wait, AiCancel? cancel) async {
  if (cancel?.cancelled == true || wait <= Duration.zero) return cancel?.cancelled != true;
  final done = Completer<void>();
  final timer = Timer(wait, done.complete);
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

class _RunState {
  final blocks = <({String text, int ms})>[];
  final text = StringBuffer();
  final calls = <ToolCallPart>[];
  final _reasoning = <int, _ReasoningBuild>{};
  ChainNode? servedBy;
  String? finishReason;

  void resetReasoning() => _reasoning.clear();

  void addReasoning(StreamChunk chunk, Provider provider, String model) {
    final build = _reasoning.putIfAbsent(chunk.reasoningIndex, _ReasoningBuild.new);
    build.text.write(chunk.delta);
    build.signature = chunk.signature ?? build.signature;
    build.encrypted = chunk.encrypted ?? build.encrypted;
    build.itemId = chunk.itemId ?? build.itemId;
    build.redacted = chunk.redacted ?? build.redacted;
    build.provider = provider;
    build.model = model;
  }

  List<ReasoningPart> reasoningParts() {
    final keys = _reasoning.keys.toList()..sort();
    return [for (final key in keys) if (_reasoning[key]!.toPart() case final part?) part];
  }
}

class _ReasoningBuild {
  final text = StringBuffer();
  String? signature;
  String? encrypted;
  String? itemId;
  String? redacted;
  Provider? provider;
  String? model;

  ReasoningPart? toPart() {
    final value = text.toString();
    if (value.trim().isEmpty && signature == null && encrypted == null && redacted == null) return null;
    return ReasoningPart(value, signature: signature, encrypted: encrypted, itemId: itemId,
      redacted: redacted, providerKind: provider?.kind, sourceProvider: provider?.id, sourceModel: model);
  }
}

Future<ChainOutcome> runChain({
  required List<ResolvedTarget> targets,
  required List<ChatTurn> messages,
  required String system,
  List<ToolSpec> tools = const [],
  required ChainOptions options,
  required AiSettings settings,
  HealthBook? health,
  RequestLog? log,
  String kind = 'chat',
  bool bypassCooldown = false,
}) async {
  final reports = <AttemptReport>[];
  final details = <AttemptReport>[];
  final run = _RunState();
  final cooldowns = settings.cooldownEnabled && !bypassCooldown ? health : null;
  final secrets = [for (final target in targets) for (final key in target.keys) key.secret];
  final failedProbes = <(String, String)>{};
  AiError? lastError;

  ChainOutcome outcome([AiError? error]) => ChainOutcome(
    text: run.text.toString(), reasoningBlocks: List.unmodifiable(run.blocks), toolCalls: List.unmodifiable(run.calls),
    reasoningParts: run.reasoningParts(), servedBy: run.servedBy, reports: List.unmodifiable(reports),
    attemptDetails: List.unmodifiable(details), error: error, finishReason: run.finishReason,
  );

  if (options.cancel?.cancelled == true) return outcome(_stopped);
  if (targets.isEmpty) return outcome(AiError(AiErrorKind.auth, L10n.current.aiSummaryNoNodes));

  for (final target in targets) {
    if (options.cancel?.cancelled == true) return outcome(_stopped);
    if (details.length >= _maxAttempts) break;
    final node = target.node;
    final provider = target.provider;
    final targetId = (provider.id, node.modelId);
    if (failedProbes.contains(targetId)) {
      options.onEvent?.call(ChainEvent(ChainEventKind.skipped, node: node, skipReason: SkipReason.cooling,
        coolingLeft: cooldowns?.targetCooling(provider.id, node.modelId)));
      continue;
    }

    final pool = target.keys.where((key) => key.secret.trim().isNotEmpty).toList();
    if (pool.isEmpty) {
      options.onEvent?.call(ChainEvent(ChainEventKind.skipped, node: node, skipReason: SkipReason.noKey));
      lastError ??= AiError(AiErrorKind.auth, L10n.current.aiErrRouteNoKey(provider.name)).redacted(secrets);
      continue;
    }

    final start = bypassCooldown ? 0 : health?.nextKeyStart(provider.id, pool.length) ?? 0;
    final keys = [...pool.skip(start), ...pool.take(start)];
    var nodeAttempts = 0;
    String? previousKey;
    AiError? nodeError;
    Duration? nextKeyReadyIn;
    var probeInFlight = false;

    keyLoop:
    for (var keyIndex = 0; keyIndex < keys.length; keyIndex++) {
      final key = keys[keyIndex];
      final keyLabel = redactSecrets(key.label, secrets);
      var retries = 0;
      var rateRetry = false;
      while (details.length < _maxAttempts) {
        if (options.cancel?.cancelled == true) return outcome(_stopped);
        final lease = cooldowns?.tryStartAttempt(providerId: provider.id, keyId: key.id, modelId: node.modelId);
        if (cooldowns != null && lease == null) {
          final left = cooldowns.keyCooling(provider.id, key.id);
          if (left == null) {
            probeInFlight = true;
          } else if (nextKeyReadyIn == null || left < nextKeyReadyIn) {
            nextKeyReadyIn = left;
          }
          options.onEvent?.call(ChainEvent(ChainEventKind.cooling, node: node, keyLabel: keyLabel, coolingLeft: left,
            skipReason: SkipReason.cooling, probeInFlight: left == null, message: left == null ? describeProbeInFlightL10n() : null));
          break;
        }

        late final ({AiError? error, int? ttftMs, TokenUsage? usage}) result;
        late final Stopwatch clock;
        try {
          if (previousKey == null) {
            options.onEvent?.call(ChainEvent(ChainEventKind.node, node: node, keyLabel: keyLabel));
          } else if (previousKey != key.id) {
            options.onEvent?.call(ChainEvent(ChainEventKind.keyRotated, node: node, keyLabel: keyLabel));
          }
          if (options.cancel?.cancelled == true) return outcome(_stopped);
          previousKey = key.id;
          nodeAttempts++;
          clock = Stopwatch()..start();
          result = await _attempt(target, key, system, messages, tools, settings, options, run, clock, secrets);
          clock.stop();
        } finally {
          lease?.release();
        }

        final error = options.cancel?.cancelled == true ? _stopped : result.error;
        final report = AttemptReport(node: node, ok: error == null, attempts: nodeAttempts, error: error,
          keyLabel: keyLabel, ttftMs: result.ttftMs, totalMs: clock.elapsedMilliseconds, usage: result.usage);
        details.add(report);
        final affectsKey = error?.kind.affectsKeyHealth ?? false;
        final affectsTarget = error?.kind.affectsTargetHealth ?? false;
        if (error == null) {
          health?.onSuccess(providerId: provider.id, keyId: key.id, modelId: node.modelId, ttftMs: result.ttftMs!);
        } else if (affectsKey || affectsTarget) {
          health?.onFailure(providerId: provider.id, keyId: key.id, modelId: node.modelId, error: error);
        }
        if (settings.requestLogEnabled) {
          log?.add(RequestLogEntry(at: DateTime.now(), kind: kind, providerName: provider.name, model: node.modelId,
            keyLabel: key.label, protocol: kindWire(provider.kind), outcome: error == null ? 'ok' : error.kind == AiErrorKind.aborted ? 'stopped' : 'error',
            status: error?.status ?? 0, errorKind: error?.kind, message: error?.message ?? '', ttftMs: result.ttftMs ?? 0,
            totalMs: report.totalMs, attempts: nodeAttempts,
            inputTokens: result.usage?.inputTokens ?? 0,
            outputTokens: result.usage?.outputTokens ?? 0,
            cacheReadTokens: result.usage?.cacheReadTokens ?? 0,
            cacheWriteTokens: result.usage?.cacheWriteTokens ?? 0), secrets: secrets);
        }

        if (error == null) {
          reports.add(report);
          if (nodeError != null) options.onEvent?.call(ChainEvent(ChainEventKind.degraded, node: node, message: describeErrorL10n(nodeError)));
          return outcome();
        }
        if (error.kind == AiErrorKind.aborted) {
          reports.add(report);
          return outcome(error);
        }

        if (affectsKey || affectsTarget) {
          final left = affectsKey ? cooldowns?.keyCooling(provider.id, key.id) : cooldowns?.targetCooling(provider.id, node.modelId);
          if (left != null) {
            options.onEvent?.call(ChainEvent(ChainEventKind.cooling, node: node, coolingLeft: left,
              skipReason: SkipReason.cooling, keyLabel: affectsKey ? keyLabel : null));
          }
        }
        if (run.servedBy != null) {
          reports.add(report);
          options.onEvent?.call(ChainEvent(ChainEventKind.failed, node: node, message: describeErrorL10n(error), keyLabel: keyLabel));
          return outcome(error);
        }

        final canRetry = retries < node.retries && details.length < _maxAttempts;
        if (error.kind == AiErrorKind.contextOverflow && options.onCompact != null) {
          var compacted = false;
          try {
            await options.onCompact!();
            compacted = true;
          } catch (cause) {
            if (toAiError(cause).kind == AiErrorKind.aborted) return outcome(_stopped);
          }
          if (options.cancel?.cancelled == true) return outcome(_stopped);
          if (compacted) {
            if (!canRetry) break keyLoop;
            retries++;
            continue;
          }
        }

        reports.add(report);
        lastError = nodeError = error;
        if (lease?.targetProbe == true && affectsTarget) {
          failedProbes.add(targetId);
          break keyLoop;
        }
        if (error.kind == AiErrorKind.auth || error.kind == AiErrorKind.quota) break;
        if (error.kind == AiErrorKind.rate) {
          final spare = keys.skip(keyIndex + 1).any((other) => cooldowns?.canTryKey(provider.id, other.id) ?? true);
          if (spare) break;
          final after = error.retryAfter;
          if (!canRetry || after == null || after.isNegative || after > _maxRateWait || (lease?.keyProbe == true && !rateRetry)) break keyLoop;
          rateRetry = true;
        } else if (!canRetry || !error.retryable || (lease?.keyProbe == true && !rateRetry)) {
          break keyLoop;
        }

        if (!await _delay(options.retryPolicy._wait(retries, error.retryAfter), options.cancel)) return outcome(_stopped);
        retries++;
      }
    }

    if (nodeAttempts == 0) {
      options.onEvent?.call(ChainEvent(ChainEventKind.skipped, node: node, skipReason: SkipReason.cooling,
        coolingLeft: nextKeyReadyIn, probeInFlight: probeInFlight, message: probeInFlight ? describeProbeInFlightL10n() : null));
    } else {
      options.onEvent?.call(ChainEvent(ChainEventKind.degraded, node: node, message: nodeError == null ? null : describeErrorL10n(nodeError)));
    }
  }

  if (options.cancel?.cancelled == true) return outcome(_stopped);
  return outcome(lastError ?? const AiError(AiErrorKind.unknown, ''));
}

Future<({AiError? error, int? ttftMs, TokenUsage? usage})> _attempt(
  ResolvedTarget target,
  ResolvedKey key,
  String system,
  List<ChatTurn> messages,
  List<ToolSpec> tools,
  AiSettings settings,
  ChainOptions options,
  _RunState run,
  Stopwatch clock,
  Iterable<String> secrets,
) async {
  run.resetReasoning();
  final pending = StringBuffer();
  final reasoningTime = Stopwatch();
  int? ttftMs;
  AiError? error;
  var usage = const TokenUsage();

  void finishReasoning() {
    if (pending.isEmpty) return;
    reasoningTime.stop();
    run.blocks.add((text: pending.toString(), ms: reasoningTime.elapsedMilliseconds));
    pending.clear();
    reasoningTime.reset();
  }

  try {
    final adapter = adapterFor(target.provider.kind);
    final request = StreamRequest(
      provider: target.provider, key: key, model: target.node.modelId, system: system, messages: messages,
      temperature: settings.temperature, maxOutput: settings.maxOutput, params: target.params, net: target.net,
      tools: tools, cancel: options.cancel, settings: settings, sessionId: options.sessionId,
      supportsVision: capsOf(settings, target.node).vision,
    );
    await for (final chunk in adapter.stream(request)) {
      if (options.cancel?.cancelled == true) throw _stopped;
      if (chunk.isUsage) {
        usage = usage.merge(chunk.usage!);
        continue;
      }
      if (chunk.isFinish) {
        run.finishReason = chunk.finishReason;
        options.onChunk(chunk);
        continue;
      }
      if (chunk.isReasoning) {
        run.addReasoning(chunk, target.provider, target.node.modelId);
        if (chunk.delta.isNotEmpty) {
          reasoningTime.start();
          pending.write(chunk.delta);
        }
      } else {
        if (chunk.delta.isEmpty && chunk.call == null) continue;
        finishReasoning();
        ttftMs ??= clock.elapsedMilliseconds;
        run.servedBy = target.node;
        run.text.write(chunk.delta);
        if (chunk.call != null) run.calls.add(chunk.call!);
      }
      options.onChunk(chunk);
      if (options.cancel?.cancelled == true) throw _stopped;
    }
    if (ttftMs == null) error = AiError(AiErrorKind.empty, L10n.current.errorEmpty);
  } catch (cause) {
    error = toAiError(cause).redacted(secrets);
  }
  if (ttftMs != null) finishReasoning();
  return (error: error, ttftMs: ttftMs, usage: usage.isEmpty ? null : usage);
}

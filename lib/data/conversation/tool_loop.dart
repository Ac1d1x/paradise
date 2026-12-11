import 'dart:async';
import 'dart:convert';

import '../ai/content.dart';
import '../ai/conversation_model.dart';
import '../../l10n/errors.dart';
import 'loop_compaction.dart';
import 'loop_events.dart';
import 'reply_tool.dart';
import 'tool_concurrency.dart';

export 'loop_events.dart';

const _skippedResult = 'Skipped because the user sent a new instruction.';
const _wrapUpPrompt = '''

# Wrap-up
You have reached this turn's tool-round limit. Do not call any more tools.
Tell the user briefly what you completed, what remains, and anything they
need to know. Be honest instead of pretending the work is finished.''';
const _repeatHint = '''

Note: this exact call has now failed with the same error three times in a row.
Repeating it is unlikely to help. Change the approach, use a different tool,
or explain the blocker to the user.''';

/// The shared multi-round tool loop.
///
/// It owns protocol ordering, context governance, read-only concurrency,
/// steering and structured events. It never knows how a bubble is split or
/// paced; presentation is entirely supplied by [onPass] and [onEvent].
Future<ToolLoopResult> runToolLoop({
  required ConversationModel model,
  required AiCancel cancel,
  required int maxPass,
  required String system,
  required List<ChatTurn> turns,
  required List<HTool> tools,
  required Future<void> Function(String delta) onText,
  void Function(String delta)? onReasoning,
  required Future<void> Function() endReasoning,
  required Future<List<ChatTurn>?> Function(ChainNode?) compact,
  required Future<ToolResultPart> Function(
          ToolCallPart call, Map<String, HTool> table)
      executeTool,
  required Future<bool> Function(ToolLoopPass pass) onPass,
  Future<void> Function(AgentLoopEvent event)? onEvent,
  Future<String?> Function()? pollSteering,
  bool Function(ToolCallPart call, HTool? tool)? canRunInParallel,
  int? contextWindowTokens,
  bool enableWrapUp = true,
}) async {
  final table = {for (final tool in tools) tool.name: tool};
  final specs = [for (final tool in table.values) tool.spec];
  final parallelCheck = canRunInParallel ??
      (call, tool) => isReadOnlyParallelSafe(
            call,
            tool,
            needsApproval: tool?.external ?? true,
          );

  var passes = 0;
  var toolRuns = 0;
  var steeringCount = 0;
  var microCompactedCount = 0;
  var wrappedUp = false;
  String? failure;
  String? finishReason;
  var baseTurnCount = turns.length;
  String? lastErrorSignature;
  var sameErrorRun = 0;

  Future<void> emit(AgentLoopEvent event) async {
    await onEvent?.call(event);
  }

  Future<void> microCompact() async {
    final inFlight = turns.sublist(baseTurnCount);
    final report = microCompactInFlight(
      inFlight,
      contextWindowTokens: contextWindowTokens,
    );
    if (!report.changed) return;
    turns
      ..removeRange(baseTurnCount, turns.length)
      ..addAll(report.turns);
    microCompactedCount += report.foldedResults;
    await emit(
      LoopMicroCompacted(report.foldedResults, report.savedChars),
    );
  }

  Future<ToolResultPart> noteResult(
      ToolCallPart call, ToolResultPart result) async {
    if (!result.isError) {
      lastErrorSignature = null;
      sameErrorRun = 0;
      return result;
    }
    final signature = '${call.name}\u0000'
        '${_canonicalJson(call.args)}\u0000${result.result}';
    if (signature == lastErrorSignature) {
      sameErrorRun++;
    } else {
      lastErrorSignature = signature;
      sameErrorRun = 1;
    }
    if (sameErrorRun != 3 || result.result.contains('three times in a row')) {
      return result;
    }
    return ToolResultPart(
      callId: result.callId,
      name: result.name,
      result: '${result.result}$_repeatHint',
      isError: true,
      images: result.images,
    );
  }

  Future<ToolResultPart> runOne(
    ToolCallPart call,
    Map<String, HTool> table,
  ) async {
    toolRuns++;
    ToolResultPart result;
    try {
      result = await executeTool(call, table);
    } catch (error) {
      result = ToolResultPart(
        callId: call.id,
        name: call.name,
        result: 'Error: $error',
        isError: true,
      );
    }
    final noted = await noteResult(call, result);
    await emit(LoopToolEnd(call, noted));
    return noted;
  }

  Future<({ConversationPass outcome, bool handled})> runModelPass({
    required bool isWrapUp,
    required int pass,
    required List<ToolSpec> passTools,
    required String passSystem,
  }) async {
    await emit(LoopPassStart(pass, isWrapUp: isWrapUp));
    final outcome = await model.runPass(
      system: passSystem,
      messages: turns,
      tools: passTools,
      cancel: cancel,
      onText: (delta) {
        onEvent?.call(LoopTextDelta(delta));
        unawaited(onText(delta));
      },
      onReasoning: onReasoning == null
          ? null
          : (delta) {
              onEvent?.call(LoopReasoningDelta(delta));
              onReasoning(delta);
            },
      onCompact: (node) async {
        if (cancel.cancelled) return;
        final inFlight = turns.sublist(baseTurnCount);
        final report = microCompactInFlight(
          inFlight,
          contextWindowTokens: contextWindowTokens,
        );
        final rebuilt = await compact(node);
        if (rebuilt == null || cancel.cancelled) return;
        if (report.changed) {
          microCompactedCount += report.foldedResults;
          await emit(
            LoopMicroCompacted(report.foldedResults, report.savedChars),
          );
        }
        turns
          ..clear()
          ..addAll(mergeCompactedHistory(rebuilt, report.turns));
        baseTurnCount = rebuilt.length;
        await emit(LoopCompacted(report.turns.length));
      },
    );
    if (cancel.cancelled) return (outcome: outcome, handled: true);
    await endReasoning();
    passes++;
    // A tool round normally ends with `tool_calls`. Keeping that first value
    // would hide a later final-text `length` (or overwrite a later `stop`),
    // so the loop reports the last non-null finish reason it actually saw.
    if (outcome.finishReason != null) finishReason = outcome.finishReason;
    final passFailure = outcome.unavailableReason ??
        (outcome.error == null
            ? null
            : describeErrorL10n(outcome.error!));
    failure = passFailure;
    final current = ToolLoopPass(
      outcome: outcome,
      failure: passFailure,
      table: table,
      isWrapUp: isWrapUp,
    );
    await emit(LoopPassEnd(current));
    final handled = await onPass(current);
    return (outcome: outcome, handled: handled);
  }

  Future<void> executeBatch(
    List<ToolCallPart> calls,
    ConversationPass outcome,
  ) async {
    final groups = adjacentParallelGroups(
      calls,
      table,
      canRunInParallel: parallelCheck,
    );
    final results = <ToolResultPart>[];
    var steeringText = '';
    var skipped = 0;
    var consumed = 0;

    for (final group in groups) {
      if (cancel.cancelled) break;
      final parallel = group.length > 1 ||
          parallelCheck(group.first, table[group.first.name]);
      await emit(LoopToolBatchStart(group, parallel: parallel));
      final batchResults = parallel
          ? await Future.wait([for (final call in group) runOne(call, table)])
          : [await runOne(group.first, table)];
      results.addAll(batchResults);
      consumed += group.length;
      if (cancel.cancelled) break;
      final steering = await pollSteering?.call();
      if (steering == null || steering.trim().isEmpty) continue;
      steeringText = steering.trim();
      while (consumed < calls.length) {
        final call = calls[consumed++];
        final skippedResult = ToolResultPart(
          callId: call.id,
          name: call.name,
          result: _skippedResult,
        );
        results.add(skippedResult);
        skipped++;
        await emit(LoopToolEnd(call, skippedResult));
      }
      break;
    }

    if (cancel.cancelled) return;
    turns.add(ChatTurn('assistant', [
      ...outcome.reasoningParts,
      if (outcome.text.trim().isNotEmpty) TextPart(outcome.text),
      ...calls,
    ]));
    turns.add(ChatTurn('tool', results));
    if (steeringText.isNotEmpty) {
      steeringCount++;
      await emit(LoopSteeringInjected(steeringText, skippedTools: skipped));
      turns.add(ChatTurn('user', [TextPart(steeringText)]));
    }
  }

  for (var pass = 0;; pass++) {
    if (cancel.cancelled) break;
    if (maxPass > 0 && pass >= maxPass) break;
    // Close the tiny race between the last batch poll and the next model pass:
    // a message that arrived in that window still turns the run instead of
    // sitting in the queue until the answer is over.
    if (pass > 0 && pollSteering != null) {
      final late = await pollSteering();
      if (late != null && late.trim().isNotEmpty) {
        steeringCount++;
        await emit(LoopSteeringInjected(late.trim()));
        turns.add(ChatTurn('user', [TextPart(late.trim())]));
      }
    }
    final step = await runModelPass(
      isWrapUp: false,
      pass: pass,
      passTools: specs,
      passSystem: system,
    );
    final outcome = step.outcome;
    if (cancel.cancelled) break;
    if (step.handled) break;
    if (outcome.toolCalls.isEmpty || table.isEmpty) break;

    await executeBatch(outcome.toolCalls, outcome);
    if (cancel.cancelled) break;
    await microCompact();
    if (maxPass > 0 && pass + 1 >= maxPass && enableWrapUp) {
      turns.add(
          ChatTurn('user', [TextPart(_wrapUpPrompt.trim(), ephemeral: true)]));
      final wrapped = await runModelPass(
        isWrapUp: true,
        pass: pass + 1,
        passTools: specs,
        passSystem: system,
      );
      wrappedUp = true;
      if (cancel.cancelled) break;
      if (wrapped.outcome.toolCalls.isNotEmpty) break;
      break;
    }
  }

  final result = ToolLoopResult(
    passes: passes,
    toolRuns: toolRuns,
    failure: failure,
    finishReason: finishReason,
    wrappedUp: wrappedUp,
    steeringCount: steeringCount,
    microCompactedCount: microCompactedCount,
  );
  await emit(LoopDone(result));
  return result;
}

String _canonicalJson(Object? value) {
  Object? normalize(Object? v) {
    if (v is Map) {
      final keys = [for (final key in v.keys) '$key']..sort();
      return {for (final key in keys) key: normalize(v[key])};
    }
    if (v is List) return [for (final item in v) normalize(item)];
    return v;
  }

  try {
    return jsonEncode(normalize(value));
  } catch (_) {
    return '$value';
  }
}


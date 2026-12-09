import '../ai/content.dart';
import '../ai/conversation_model.dart';
import '../../l10n/errors.dart';
import 'reply_tool.dart';

/// One completed pass plus the shared error classification.
class ToolLoopPass {
  const ToolLoopPass({
    required this.outcome,
    required this.failure,
    required this.table,
  });

  final ConversationPass outcome;

  /// The routing or stream error in display form, or null when the pass was
  /// clean.
  final String? failure;

  final Map<String, HTool> table;

  bool get hasText => outcome.text.trim().isNotEmpty;
  bool get hasCalls => outcome.toolCalls.isNotEmpty;
}

typedef ToolLoopResult = ({int passes, int toolRuns, String? failure});

/// The shared multi-round tool loop.
///
/// It owns exactly the protocol mechanics: call [ConversationModel.runPass],
/// keep the reasoning parts, preserve the assistant/tool transcript order,
/// apply context compaction in place, and stop on cancellation. Display
/// pacing, error notices and status transitions are supplied by [onPass].
///
/// Returning true from [onPass] means the caller has handled a terminal pass
/// and the loop stops before executing any tools.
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
}) async {
  final table = {for (final tool in tools) tool.name: tool};
  final specs = [for (final tool in table.values) tool.spec];
  var passes = 0;
  var toolRuns = 0;
  String? failure;

  for (var pass = 0;
      !cancel.cancelled && (maxPass <= 0 || pass < maxPass);
      pass++) {
    final outcome = await model.runPass(
      system: system,
      messages: turns,
      tools: specs,
      cancel: cancel,
      onText: onText,
      onReasoning: onReasoning,
      onCompact: (node) async {
        final rebuilt = await compact(node);
        if (rebuilt == null || cancel.cancelled) return;
        turns
          ..clear()
          ..addAll(rebuilt);
      },
    );
    if (cancel.cancelled) break;
    await endReasoning();
    passes++;

    final passFailure = outcome.unavailableReason ??
        (outcome.error == null ? null : describeErrorL10n(outcome.error!));
    failure = passFailure;
    final current = ToolLoopPass(
      outcome: outcome,
      failure: passFailure,
      table: table,
    );
    if (await onPass(current)) break;
    if (!current.hasCalls || table.isEmpty) break;

    turns.add(ChatTurn('assistant', [
      ...outcome.reasoningParts,
      if (current.hasText) TextPart(outcome.text),
      ...outcome.toolCalls,
    ]));
    final results = <ContentPart>[];
    for (final call in outcome.toolCalls) {
      if (cancel.cancelled) break;
      toolRuns++;
      results.add(await executeTool(call, table));
    }
    if (cancel.cancelled) break;
    turns.add(ChatTurn('tool', results));
  }

  return (passes: passes, toolRuns: toolRuns, failure: failure);
}

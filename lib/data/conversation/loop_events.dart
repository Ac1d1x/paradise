import '../ai/content.dart';
import '../ai/conversation_model.dart';
import 'reply_tool.dart';

/// One completed pass plus the shared error classification.
class ToolLoopPass {
  const ToolLoopPass({
    required this.outcome,
    required this.failure,
    required this.table,
    this.isWrapUp = false,
  });

  final ConversationPass outcome;

  /// The routing or stream error in display form, or null when the pass was
  /// clean.
  final String? failure;

  final Map<String, HTool> table;
  final bool isWrapUp;

  bool get hasText => outcome.text.trim().isNotEmpty;
  bool get hasCalls => outcome.toolCalls.isNotEmpty;
}

class ToolLoopResult {
  const ToolLoopResult({
    required this.passes,
    required this.toolRuns,
    required this.failure,
    this.finishReason,
    this.wrappedUp = false,
    this.steeringCount = 0,
    this.microCompactedCount = 0,
  });

  final int passes;
  final int toolRuns;
  final String? failure;
  final String? finishReason;
  final bool wrappedUp;
  final int steeringCount;
  final int microCompactedCount;
}

/// Structural loop events. The kernel emits these; the presentation layers
/// decide what, if anything, they should render.
sealed class AgentLoopEvent {
  const AgentLoopEvent();
}

class LoopPassStart extends AgentLoopEvent {
  const LoopPassStart(this.pass, {this.isWrapUp = false});
  final int pass;
  final bool isWrapUp;
}

class LoopTextDelta extends AgentLoopEvent {
  const LoopTextDelta(this.delta);
  final String delta;
}

class LoopReasoningDelta extends AgentLoopEvent {
  const LoopReasoningDelta(this.delta);
  final String delta;
}

class LoopPassEnd extends AgentLoopEvent {
  const LoopPassEnd(this.pass);
  final ToolLoopPass pass;
}

class LoopToolBatchStart extends AgentLoopEvent {
  const LoopToolBatchStart(this.calls, {required this.parallel});
  final List<ToolCallPart> calls;
  final bool parallel;
}

class LoopToolEnd extends AgentLoopEvent {
  const LoopToolEnd(this.call, this.result);
  final ToolCallPart call;
  final ToolResultPart result;
}

class LoopSteeringInjected extends AgentLoopEvent {
  const LoopSteeringInjected(this.text, {this.skippedTools = 0});
  final String text;
  final int skippedTools;
}

class LoopMicroCompacted extends AgentLoopEvent {
  const LoopMicroCompacted(this.foldedResults, this.savedChars);
  final int foldedResults;
  final int savedChars;
}

class LoopCompacted extends AgentLoopEvent {
  const LoopCompacted(this.preservedInFlightTurns);
  final int preservedInFlightTurns;
}

class LoopDone extends AgentLoopEvent {
  const LoopDone(this.result);
  final ToolLoopResult result;
}

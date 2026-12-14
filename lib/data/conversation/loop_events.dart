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
  });

  final int passes;
  final int toolRuns;
  final String? failure;
  final String? finishReason;
  final bool wrappedUp;
  final int steeringCount;
}

/// Structural loop events. The kernel emits these; the presentation layers
/// decide what, if anything, they should render.
///
/// Every class here has a handler in `reply_pipeline.dart`. An event with no
/// handler is worse than no event: it allocates on every stream delta or tool
/// call, and it invites a future reader to trust a stream that is never
/// delivered. Text and reasoning deltas already travel through the `onText` /
/// `onReasoning` callbacks and tool results through `onPass`, so a delta or
/// tool event has nothing left to say.
sealed class AgentLoopEvent {
  const AgentLoopEvent();
}

class LoopPassStart extends AgentLoopEvent {
  const LoopPassStart(this.pass, {this.isWrapUp = false});
  final int pass;
  final bool isWrapUp;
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

class LoopSteeringInjected extends AgentLoopEvent {
  const LoopSteeringInjected(this.text, {this.skippedTools = 0});
  final String text;
  final int skippedTools;
}

class LoopDone extends AgentLoopEvent {
  const LoopDone(this.result);
  final ToolLoopResult result;
}

import '../ai/content.dart';
import '../ai/conversation_model.dart';

/// One completed pass plus the shared error classification.
class ToolLoopPass {
  const ToolLoopPass({
    required this.outcome,
    required this.failure,
    this.isWrapUp = false,
  });

  final ConversationPass outcome;

  /// The routing or stream error in display form, or null when the pass was
  /// clean.
  final String? failure;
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

/// Structural loop events. Every class here has a handler in `reply_pipeline.dart`.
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

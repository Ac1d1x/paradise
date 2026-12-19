import '../../l10n/errors.dart';
import '../../l10n/x.dart';
import '../ai/content.dart';
import '../ai/conversation_model.dart';
import 'reply_run.dart';
import 'reply_sink.dart';
import 'reply_tool.dart';
import 'tool_loop.dart';

typedef PreparedReply = ({
  String system,
  List<ChatTurn> turns,
  List<HTool> tools
});

/// Runs one prepared reply through the shared loop.
///
/// This is the only place the app calls [runToolLoop]. Both the standard
/// stream and the humanized engine reach this entry, and only the [ReplySink]
/// changes: protocol handling, steering, tool execution and persistence stay
/// in one implementation.
Future<ToolLoopResult?> runReplyPipeline({
  required ConversationRun run,
  required ConversationModel model,
  required int maxPass,
  required String system,
  required List<ChatTurn> turns,
  required List<HTool> tools,
  required ReplySink sink,
  required Future<List<ChatTurn>?> Function(ModelRef?) compact,
  required Future<ToolResultPart> Function(ToolCallPart, Map<String, HTool>)
      executeTool,
  void Function(String delta)? onReasoning,
  Future<void> Function()? endReasoning,
  Future<String?> Function()? pollSteering,
  bool Function(ToolCallPart, HTool?)? canRunInParallel,
  int? contextWindowTokens,
  bool enableWrapUp = true,
}) async {
  try {
    final result = await runToolLoop(
      model: model,
      cancel: run.token,
      maxPass: tools.isEmpty ? 1 : maxPass,
      system: system,
      turns: turns,
      tools: tools,
      onText: sink.onText,
      onReasoning: onReasoning,
      endReasoning: endReasoning ?? () async {},
      compact: compact,
      executeTool: executeTool,
      onPass: (pass) async {
        if (run.cancelled) return true;
        await sink.onPassEnd(pass);
        if (run.cancelled) return true;
        if (pass.failure != null) {
          await sink.onPassFailure(pass.failure!);
          return true;
        }
        if (!pass.hasText && !pass.hasCalls) {
          await sink.onPassFailure('');
          return true;
        }
        return !pass.hasCalls;
      },
      onEvent: (event) async {
        if (run.cancelled) return;
        switch (event) {
          case LoopPassStart():
            run.steerable = false;
            await sink.onPassStart(isWrapUp: event.isWrapUp);
          case LoopPassEnd(:final pass):
            run.steerable = pass.hasCalls;
          case LoopToolBatchStart():
            await sink.flushBeforeTools();
          case LoopSteeringInjected(:final text, :final skippedTools):
            run.steerable = false;
            await sink.onSteering(text, skippedTools: skippedTools);
          case LoopDone(:final result):
            run.steerable = false;
            await sink.onLoopResult(result);
        }
      },
      pollSteering: pollSteering,
      canRunInParallel: canRunInParallel,
      contextWindowTokens: contextWindowTokens,
      enableWrapUp: enableWrapUp,
    );
    return result;
  } on AiError catch (error) {
    await sink.onFatalFailure(describeErrorL10n(error));
    return null;
  } catch (error) {
    await sink.onFatalFailure('${L10n.current.errorUnknown}: $error');
    return null;
  } finally {
    if (run.cancelled) {
      await sink.abort();
    } else {
      await sink.finish();
    }
  }
}

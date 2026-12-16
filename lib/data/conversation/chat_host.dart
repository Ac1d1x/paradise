import '../ai/content.dart';
import '../ai/conversation_model.dart' show ChatTurn, ModelRef;
import '../ai/errors.dart' show AiCancel;
import '../ai_config.dart';
import '../models.dart';
import 'capability_assembler.dart';
import 'reply_run.dart';
import 'reply_sink.dart';
import 'reply_tool.dart';

typedef GenerationSend = Future<Msg?> Function(
  String text, {
  MsgKind kind,
  Map<String, dynamic>? data,
});

/// Per-reply presentation and context hooks supplied by the composition layer.
///
/// Keeps `ChatController` as the single reply pipeline while staying decoupled
/// from `lib/data/human/`.
abstract class ReplySession {
  ReplySink get sink;
  bool get isProactive;

  Future<AssembledCapabilities> assembleCapabilities();

  List<ChatTurn> decorateTurns(
    List<ChatTurn> turns, {
    required bool hasAnyTools,
  });

  void finish({
    required bool cancelled,
    required String? failure,
    required int delivered,
    required int toolRuns,
  });
}

/// Cross-domain operations the conversation runtime needs without importing
/// `Store`, `human/`, or `workspace/`.
abstract class ChatRuntimeHost {
  void bump({bool dataChanged = true});
  void backupDirty();

  AiConfig? get ai;
  void noteServing(String model);

  bool get humanOn;
  int get humanInboundDebounceMs;
  void humanOnUser(Chat chat);
  String humanDescribeFor(Chat chat, Msg message, {String? body});
  String stickerMeaning(String id);

  /// Runs companion-domain side effects (memory & inner monologue distillation)
  /// alongside a history compaction so prompt prefixes only reset once.
  Future<void> onHistoryCompacted(
    Chat chat,
    ModelRef? fallback, {
    AiCancel? cancel,
  });

  /// Splits edited assistant text into multiple bubbles when humanized mode is on.
  List<String> splitEditedAssistantText(String text);

  /// Creates the active reply session (humanized or streaming) for one run.
  ReplySession beginReplySession(
    Chat chat,
    ConversationRun run, {
    Object? trigger,
    required Msg Function(String text,
            {required bool streaming, MsgKind kind, Map<String, dynamic>? data})
        appendPlain,
    required void Function(int from, int to) advance,
    required void Function(String text) service,
  });

  /// Records a pre-run unavailability reason on a proactive trigger, if any.
  void noteTriggerFailure(Object? trigger, String reason);

  void closeWorkspaceSessions(String chatId);

  Future<ToolResultPart> invokeTool(
      ToolCallPart call, Map<String, HTool> tools);
  String mcpServerFor(Chat chat, ToolCallPart call);
  void logTool(String line);
}

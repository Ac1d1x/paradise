import '../ai/content.dart';
import '../ai/conversation_model.dart' show AiCancel;
import '../ai_config.dart';
import '../models.dart';
import 'capability_assembler.dart';
import 'reply_tool.dart';
import 'reply_run.dart';

typedef GenerationSend = Future<Msg?> Function(
  String text, {
  MsgKind kind,
  Map<String, dynamic>? data,
});

/// Cross-domain operations the conversation runtime needs but must not import.
///
/// Humanization, Agent prompt assembly, workspace execution and MCP all stay on
/// the composition side of this port. The conversation module only sees the
/// capability, never `Store`, `human/` or `agent/`.
abstract class ChatRuntimeHost {
  void bump({bool dataChanged = true});
  void backupDirty();

  AiConfig? get ai;
  void noteServing(String model);

  bool get humanOn;
  int get humanInboundDebounceMs;
  void humanInterrupt(Chat chat);
  void humanOnUser(Chat chat, String text);
  Future<bool> humanReply(Chat chat);
  String humanDescribeFor(Chat chat, Msg message);
  String stickerMeaning(String id);

  List<HTool> generationTools(
    Chat chat, {
    required GenerationSend send,
    AiCancel? cancel,
  });

  Future<AssembledCapabilities> capabilitiesFor(
    Chat chat,
    ConversationRun run, {
    required GenerationSend send,
  });

  void closeWorkspaceSessions(String chatId);

  Future<ToolResultPart> invokeTool(
      ToolCallPart call, Map<String, HTool> tools);
  String mcpServerFor(Chat chat, ToolCallPart call);
  void logTool(String line);

}

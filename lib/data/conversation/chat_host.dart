import 'dart:typed_data';

import '../ai/content.dart';
import '../ai/conversation_model.dart' show AiCancel;
import '../ai_config.dart';
import '../models.dart';
import '../speech_config.dart';
import 'capability_assembler.dart';
import 'card_tool.dart';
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
  SpeechConfig? get speech;
  void noteServing(String model);

  bool get humanOn;
  int get humanInboundDebounceMs;
  void humanInterrupt(Chat chat);
  void humanOnUser(Chat chat, String text);
  Future<bool> humanReply(Chat chat);
  String humanDescribe(Msg message);
  String humanDescribeFor(Chat chat, Msg message);
  String stickerMeaning(String id);

  List<HTool> generationTools(
    Chat chat, {
    required GenerationSend send,
    AiCancel? cancel,
  });

  bool canSeeImages(Chat chat);
  bool humanToolsOn(Chat chat);
  CapabilitySwitches capabilitySwitches(Chat chat);
  Future<AssembledCapabilities> capabilitiesFor(
    Chat chat,
    ConversationRun run, {
    required GenerationSend send,
  });

  Future<List<HTool>> workspaceTools(Chat chat, [ConversationRun? run]);
  Future<String?> workspacePrompt(Chat chat);
  int workspaceLocalToolCount(Chat chat);
  Future<Uint8List> workspaceReadBytes(Chat chat, String path);
  void closeWorkspaceSessions(String chatId);

  HTool? sendCardTool(Chat chat, {required CardSend send});

  Future<ToolResultPart> invokeTool(
      ToolCallPart call, Map<String, HTool> tools);
  String mcpServerFor(Chat chat, ToolCallPart call);
  void logTool(String line);

  List<HTool> agentTools(
    Chat chat,
    ConversationRun run, {
    required List<HTool> workspaceTools,
    required HTool? skillTool,
    required HTool? sendCard,
    required List<HTool> generationTools,
  });

  String agentSystemPrompt(
    Chat chat,
    String base, {
    required String? workspacePrompt,
    required int workspaceToolCount,
    required HTool? skillTool,
    required bool hasSendCard,
    required int generationToolCount,
  });
}

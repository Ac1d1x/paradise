import 'dart:typed_data';

import '../ai/content.dart' show ToolResultPart;
import '../ai/conversation_model.dart';
import '../conversation/capability_assembler.dart';
import '../conversation/reply_run.dart';
import '../conversation/reply_tool.dart';
import '../models.dart';
import '../world_book/world_store.dart';
import 'companion_engine.dart';
import 'hub.dart';
import 'tools/companion_tool_context.dart';

/// Humanized conversation facade.
///
/// The engine lives in `companion_engine.dart`; the 27 tools live under
/// `human/tools/`. This file keeps the public type and constructor the rest of
/// the app already uses.
export 'companion_engine.dart';
export '../conversation/tikz_guard.dart' show looksLikeTikz;

class CompanionConversation extends CompanionEngine {
  CompanionConversation({
    required HumanHub? Function() hub,
    required Iterable<Chat> Function() chats,
    required Chat? Function() latestChat,
    required Map<String, ConversationRun> activeRuns,
    required String Function() nextId,
    required String? Function() openChatId,
    required bool Function() hapticsEnabled,
    required void Function(Chat, int, int) advance,
    required void Function() save,
    required void Function(Chat, String) service,
    required String Function(Msg) describe,
    required String Function(Chat) systemPrompt,
    required Future<List<ChatTurn>> Function(Chat, String,
            {AiCancel? cancel})
        preparedHistory,
    required Future<List<ChatTurn>?> Function(Chat, ChainNode?,
            {AiCancel? cancel})
        compact,
    required ConversationModel? Function(Chat, {bool trackServing}) modelFor,
    int? Function(Chat)? contextWindowFor,
    required bool Function(Chat) thinkingFor,
    required CapabilitySwitches Function(Chat) capabilitySwitches,
    required String Function(Chat) skillPrompt,
    required int Function() maxPasses,
    required bool Function(Chat) canSeeImages,
    required void Function(Chat, String) traceThinking,
    required void Function(Chat) endThinking,
    required Future<List<HTool>> Function(Chat, ConversationRun) workspaceTools,
    required Future<String?> Function(Chat) workspacePrompt,
    required Future<Uint8List> Function(Chat, String) workspaceReadBytes,
    void Function(String chatId)? closeWorkspaceSessions,
    required HTool? Function(Chat) skillToolFor,
    required List<HTool> Function(Chat,
            {required CompanionToolSend send, AiCancel? cancel})
        genTools,
    required String Function(Chat) worldEditablePrompt,
    required String Function(Chat) genPrompt,
    required Future<ToolResultPart> Function(
            Chat, ConversationRun, ToolCallPart, Map<String, HTool>)
        executeTool,
    required Future<String> Function(Chat, Msg, ConversationRun) waitForPoll,
    required void Function(String) cancelAskForChat,
    required WorldStore worldBooks,
  }) : super(
          hub: hub,
          chats: chats,
          latestChat: latestChat,
          activeRuns: activeRuns,
          nextId: nextId,
          openChatId: openChatId,
          hapticsEnabled: hapticsEnabled,
          advance: advance,
          save: save,
          service: service,
          describe: describe,
          systemPrompt: systemPrompt,
          preparedHistory: preparedHistory,
          compact: compact,
          modelFor: modelFor,
          contextWindowFor: contextWindowFor,
          thinkingFor: thinkingFor,
          capabilitySwitches: capabilitySwitches,
          skillPrompt: skillPrompt,
          maxPasses: maxPasses,
          canSeeImages: canSeeImages,
          traceThinking: traceThinking,
          endThinking: endThinking,
          workspaceTools: workspaceTools,
          workspacePrompt: workspacePrompt,
          workspaceReadBytes: workspaceReadBytes,
          closeWorkspaceSessions: closeWorkspaceSessions,
          skillToolFor: skillToolFor,
          genTools: genTools,
          worldEditablePrompt: worldEditablePrompt,
          genPrompt: genPrompt,
          executeTool: executeTool,
          waitForPoll: waitForPoll,
          cancelAskForChat: cancelAskForChat,
          worldBooks: worldBooks,
        );
}

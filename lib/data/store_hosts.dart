import 'dart:async';

import 'settings/store_settings.dart';
import 'persona/persona_store.dart';
import 'backup/backup.dart';
import 'conversation/chat_controller.dart';
import 'workspace/workspace.dart';

import 'ai/content.dart';
import 'ai/conversation_model.dart' show ChatTurn;
import 'ai_config.dart';
import 'backup/backup_host.dart';
import 'capability_composer.dart';
import 'conversation/capability_assembler.dart';
import 'conversation/card_tool.dart' as cards;
import 'conversation/chat_host.dart';
import 'conversation/reply_run.dart';
import 'conversation/reply_sink.dart';
import 'conversation/reply_tool_executor.dart';
import 'human/engine/bubble_splitter.dart';
import 'human/engine/human_run_state.dart';
import 'human/engine/proactive_queue.dart';
import 'human/hub.dart';
import 'human/human_models.dart';
import 'models.dart';
import 'recall/embedding/embedder.dart';
import 'skills/skill_store.dart';
import 'speech_config.dart';
import 'store.dart';
import 'web/web_tools.dart';
import 'world_book/world_store.dart';

/// Composition-side adapters implementing narrow domain ports.
class StoreBackupHost implements BackupHost {
  StoreBackupHost(this._s, this.settings, this.cardsStore, this._controller);
  final ChatController Function() _controller;
  ChatController get controller => _controller();
  final StoreSettings settings;
  final PersonaStore cardsStore;
  final Store _s;

  @override
  Iterable<String> get chatIds => _s.chats.map((c) => c.id);
  @override
  Future<({List<Map<String, dynamic>> chats, Map<String, dynamic>? recall})>
      exportChats() => _s.exportChatState();
  @override
  List<Map<String, dynamic>> exportPersonas() => cardsStore.exportBackup();
  @override
  HumanHub? get human => _s.human;
  @override
  AiConfig? get ai => _s.aiOrNull;
  @override
  SpeechConfig? get speech => _s.speechOrNull;
  @override
  WorldStore? get worldBooks => _s.worldBooks;
  @override
  SkillStore? get skills => _s.skills;
  @override
  bool get loadReliable => _s.loadReliable;
  @override
  bool get onboarded => _s.onboarded;

  @override
  Map<String, dynamic> exportSettings() => {
        ...settings.exportBackup(),
        'userBio': cardsStore.userBio,
        'personaSelection': cardsStore.exportSelection(),
        'web': _s.webConfig.exportBackup(),
        'tools': _s.tools.exportBackup(),
      };

  @override
  int applySettings(Map<String, dynamic> settings, {required bool merge}) {
    final previous = this.settings.recall;
    var n = this.settings.importBackup(settings, merge: merge);
    RecallEmbeddingRuntime.configureIdleUnloadMinutes(
        this.settings.recall.idleUnloadMinutes);
    _s.recallCoordinator.settingsChanged(previous);
    if (settings['web'] is Map) {
      final changed = _s.webConfig.importBackup(
        (settings['web'] as Map).cast<String, dynamic>(),
        overwrite: !merge,
      );
      if (changed) n++;
    }
    if (settings['tools'] case final Map<String, dynamic> tools) {
      if (_s.tools.importBackup(tools, overwrite: !merge)) n++;
    }
    return n;
  }

  @override
  Future<void> beginRestore(Set<String> ids) async {
    _s.proactive.paused = true;
    await controller.runner.stopAndDrain(ids);
    await _s.proactive.drain(ids);
    controller.persistence.frozen.addAll(ids);
    await _s.flush();
  }

  @override
  void endRestore(Set<String> ids) {
    controller.persistence.frozen.removeAll(ids);
    controller.runner.blocked.removeAll(ids);
    _s.proactive.paused = controller.runner.closing;
  }
  @override
  Future<void> replaceChats(List<Chat> chats, Map<String,dynamic>? recall) {
    for (final chat in chats) {
      if (_s.workspace.byId(chat.ws.workspaceId) == null) chat.ws = WorkspaceBinding();
    }
    return controller.persistence.restoreChats(chats, recall, _installRestoredChat);
  }

  @override
  Future<void> upsertRestoredChat(Chat chat, Object? recall) {
    if (_s.workspace.byId(chat.ws.workspaceId) == null) chat.ws = WorkspaceBinding();
    return _s.restoreChatState(chat, recall, () => _installRestoredChat(chat));
  }

  @override
  Future<void> restoreGlobalRecall(Object recall, {required bool overwrite}) =>
      _s.restoreGlobalRecall(recall, overwrite: overwrite);

  @override
  void migrateLegacyInnerMonologue(bool value) =>
      settings.migrateLegacyInnerMonologue(value);

  void _installRestoredChat(Chat chat) {
    final at = _s.chats.indexWhere((e) => e.id == chat.id);
    if (at >= 0) {
      _s.unlistenChat(_s.chats[at]);
      _s.chats[at] = chat;
    } else {
      _s.chats.add(chat);
    }
    _s.listenChat(chat);
  }

  @override
  void importPersonas(BackupDoc doc, BackupReport report,
          {required bool overwrite}) =>
      cardsStore.importBackup(doc, report, overwrite: overwrite);
  @override
  bool get streaming => _s.chats.any(_s.busy);
  @override
  void restoreCompleted() => _s.bump();
  @override
  void bump({bool dataChanged = true}) => _s.bump(dataChanged: dataChanged);
}

class StoreChatHost implements ChatRuntimeHost {
  StoreChatHost(this._s);
  final Store _s;

  @override
  void bump({bool dataChanged = true}) => _s.bump(dataChanged: dataChanged);
  @override
  void backupDirty() => _s.markBackupDirty();
  @override
  AiConfig? get ai => _s.aiOrNull;
  @override
  void noteServing(String model) => _s.lastServedBy = model;
  @override
  void checkpointCommitted(Chat chat) => _s.checkpointCommitted(chat);
  @override
  bool get humanOn => _s.humanOn;
  @override
  int get humanInboundDebounceMs => _s.human?.settings.inboundDebounceMs ?? 0;
  @override
  void humanOnUser(Chat chat) => _s.humanOnUser(chat);
  @override
  String stickerMeaning(String id) => _s.stickerMeaning(id);
  @override
  List<String> splitEditedAssistantText(String text) => splitBubbleText(text);

  @override
  ReplySession beginReplySession(
    Chat chat,
    ConversationRun run, {
    Object? trigger,
    required Msg Function(String text,
            {required bool streaming, MsgKind kind, Map<String, dynamic>? data})
        appendPlain,
    required void Function(String text) service,
  }) {
    final task = trigger is ScheduledTask ? trigger : null;
    if (_s.human?.settings.splitEngineEnabled == true) {
      final built = _s.humanMode.createSink(
        chat,
        run,
        proactive: task != null,
      );
      return _UnifiedReplySession(
        store: _s,
        chat: chat,
        run: run,
        sink: built.sink,
        task: task,
        humanEnv: built.env,
        restoreStatus: built.restoreStatus,
        sendCardMsg: (text, {kind = MsgKind.text, data}) => _s.humanMode
            .sendPaced(chat, built.env, text, kind: kind, data: data),
      );
    }

    final sink = StreamReplySink(
      chat: chat,
      cancel: run.token,
      proactive: task != null,
      append: (text, {required streaming}) =>
          appendPlain(text, streaming: streaming),
      notice: service,
    );
    run.onInterrupt = sink.flush;
    return _UnifiedReplySession(
      store: _s,
      chat: chat,
      run: run,
      sink: sink,
      task: task,
      humanEnv: null,
      restoreStatus: null,
      sendCardMsg: (text, {kind = MsgKind.text, data}) async =>
          appendPlain(text, streaming: false, kind: kind, data: data),
    );
  }

  @override
  void noteTriggerFailure(Object? trigger, String reason) {
    if (trigger is ScheduledTask) trigger.note = reason;
  }

  @override
  bool workspaceActive(Chat chat) =>
      _s.wsActive(chat) && _s.wsLocalToolCount(chat) > 0;
  @override
  void closeWorkspaceSessions(String chatId) =>
      _s.closeWorkspaceSessions(chatId);

  @override
  Future<ToolResultPart> invokeTool(
      ToolCallPart call, Map<String, HTool> tools, ConversationRun run) {
    return executeReplyTool(
      call,
      tools,
      cancel: run.token,
      permFor: _s.tools.permFor,
      askHandler: _s.tools.askHandler,
    );
  }

  @override
  String mcpServerFor(Chat chat, ToolCallPart call) {
    if (!_s.mcpEnabled) return '';
    if (call.name == 'mcp' &&
        '${call.args['action'] ?? ''}'.trim().toLowerCase() == 'call') {
      final key = '${call.args['tool'] ?? ''}';
      return _s.tools.mcp.tools
              .where((tool) => tool.key == key)
              .firstOrNull
              ?.serverName ??
          '';
    }
    return '';
  }

  @override
  void logTool(String line) => _s.tools.logTool(line);
}

class _UnifiedReplySession implements ReplySession {
  _UnifiedReplySession({
    required this.store,
    required this.chat,
    required this.run,
    required this.sink,
    required this.task,
    required this.humanEnv,
    required this.restoreStatus,
    required this.sendCardMsg,
  });

  final Store store;
  final Chat chat;
  final ConversationRun run;
  @override
  final ReplySink sink;
  final ScheduledTask? task;
  final HumanRunState? humanEnv;
  final StatusKind? restoreStatus;
  final cards.CardSend sendCardMsg;

  @override
  Future<AssembledCapabilities> assembleCapabilities() async {
    final switches = store.capabilitySwitches(chat);
    final workspaceTools = switches.workspaceEnabled
        ? await store.wsTools(chat, run)
        : const <HTool>[];
    final canReadWorkspace =
        switches.workspaceEnabled && store.wsFor(chat) != null;
    final transferEnabled = store.humanToolsOn(chat) &&
        (store.human?.settings.transferCards ?? false);
    final sendCard = cards.sendCardTool(
      send: (text, {kind = MsgKind.text, data}) async {
        if (run.cancelled) return null;
        final sent = await sendCardMsg(text, kind: kind, data: data);
        if (sent != null) run.deliveredCards++;
        return sent;
      },
      readBytes:
          canReadWorkspace ? (path) => store.wsReadBytes(chat, path) : null,
      transfer: transferEnabled
          ? ({required amount, required note, required kind}) async {
              final id =
                  'tx_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
              return (id: id, amount: double.parse(amount.toStringAsFixed(2)));
            }
          : null,
    );
    final humanTools = switches.humanToolsEnabled
        ? store.humanMode.buildTools(chat)
        : const <HTool>[];

    return CapabilityComposer(tools: store.tools).assemble(
      switches: switches,
      sendCard: sendCard,
      ask: (question, options, {required multi}) => store.askQuestionPoll(
        chat,
        run,
        question,
        options,
        multi: multi,
        send: sendCardMsg,
      ),
      humanTools: humanTools,
      humanEnginePrompt: store.human != null
          ? () => store.humanMode.staticEnginePrompt(chat.id)
          : null,
      workspaceTools: workspaceTools,
      workspacePrompt:
          switches.workspaceEnabled ? await store.wsPrompt(chat) : null,
      skillTool: store.skillToolFor(chat),
      skillsPrompt: store.skillFragmentFor(chat),
      webTools: switches.webEnabled
          ? buildWebTools(config: store.webConfig, cancel: run.token)
          : const [],
    );
  }

  @override
  List<ChatTurn> decorateTurns(
    List<ChatTurn> turns, {
    required bool hasAnyTools,
  }) {
    if (humanEnv != null && store.humanOn) {
      return store.humanMode.decorateTurns(
        chat,
        turns,
        task: task,
        humanToolsEnabled: store.humanToolsOn(chat),
        hasAnyTools: hasAnyTools,
      );
    }
    return store.humanMode.decoratePlainTurns(turns, task: task);
  }

  @override
  void finish({
    required bool cancelled,
    required String? failure,
    required int delivered,
  }) {
    if (humanEnv == null && !cancelled && delivered > 0) {
      chat.human.noteAi(store.nowMs);
    }
    store.humanMode.settleAfterReply(
      chat,
      cancelled: cancelled,
      restoreStatus: restoreStatus,
      task: task,
      failure: failure,
      delivered: delivered,
    );
    if (!cancelled && failure == null && delivered > 0) {
      unawaited(store.speech.autoPlay(
          chat,
          sink.spokenMessages,
          store.speechConfig,
          store.aiOrNull,
          () => store.humanMode.isViewing(chat)));
    }
  }
}

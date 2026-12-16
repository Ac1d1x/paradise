import 'dart:async';

import 'settings/store_settings.dart';
import 'persona/persona_store.dart';
import 'backup/backup.dart';
import 'workspace/workspace.dart';

import '../core/speech.dart';
import 'ai/content.dart';
import 'ai/conversation_model.dart' show ChatTurn, ModelRef;
import 'ai/errors.dart' show AiCancel;
import 'ai/schema.dart' show TtsEngine;
import 'ai_config.dart';
import 'backup/backup_host.dart';
import 'capability_composer.dart';
import 'conversation/capability_assembler.dart';
import 'conversation/card_tool.dart' as cards;
import 'conversation/chat_host.dart';
import 'conversation/reply_run.dart';
import 'conversation/reply_sink.dart';
import 'conversation/reply_tool.dart';
import 'conversation/reply_tool_executor.dart';
import 'gen_prefs.dart';
import 'human/engine/bubble_splitter.dart';
import 'human/engine/human_run_state.dart';
import 'human/engine/proactive_queue.dart';
import 'human/hub.dart';
import 'human/human_models.dart';
import 'image_gen_config.dart';
import 'models.dart';
import 'skills/skill_store.dart';
import 'speech_config.dart';
import 'store.dart';
import 'web/web_tools.dart';
import 'world_book/world_store.dart';

/// Composition-side adapters implementing narrow domain ports.
class StoreBackupHost implements BackupHost {
  StoreBackupHost(this._s, this.settings, this.cardsStore);
  final StoreSettings settings;
  final PersonaStore cardsStore;
  final Store _s;

  @override
  Iterable<String> get chatIds => _s.chats.map((c) => c.id);
  @override
  List<Map<String,dynamic>> exportChats() => [for (final c in _s.chats) c.toJson()];
  @override
  List<Map<String,dynamic>> exportPersonas() => cardsStore.exportBackup();
  @override
  HumanHub? get human => _s.human;
  @override
  AiConfig? get ai => _s.aiOrNull;
  @override
  SpeechConfig? get speech => _s.speechOrNull;
  @override
  ImageGenConfig? get imageGen => _s.imageGenOrNull;
  @override
  WorldStore? get worldBooks => _s.worldBooks;
  @override
  SkillStore? get skills => _s.skills;
  @override
  bool get loadReliable => _s.loadReliable;
  @override
  bool get onboarded => _s.onboarded;

  @override
  Map<String,dynamic> exportSettings() => {
    ...settings.exportBackup(),
    'userBio': cardsStore.userBio,
    if (_s.imageGenOrNull != null) 'imageGen': _s.imageGenOrNull!.exportBackup(),
    'web': _s.webConfig.exportBackup(),
    'tools': _s.tools.exportBackup(),
  };

  @override
  int applySettings(Map<String,dynamic> settings, {required bool merge}) {
    var n = this.settings.importBackup(settings, merge: merge);
    if (settings['imageGen'] is Map && _s.imageGenOrNull != null) {
      final changed = _s.imageGenOrNull!.importBackup(
        (settings['imageGen'] as Map).cast<String, dynamic>(),
        merge: merge,
      );
      if (changed) n++;
    }
    if (settings['web'] is Map) {
      final changed = _s.webConfig.importBackup(
        (settings['web'] as Map).cast<String, dynamic>(),
        overwrite: !merge,
      );
      if (changed) n++;
    }
    if (settings['tools'] case final Map<String,dynamic> tools) {
      if (_s.tools.importBackup(tools, overwrite: !merge)) n++;
    }
    return n;
  }

  @override
  void upsertRestoredChat(Chat chat) {
    if (_s.workspace.byId(chat.ws.workspaceId) == null) chat.ws = WorkspaceBinding();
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
  void importPersonas(BackupDoc doc, BackupReport report, {required bool overwrite}) => cardsStore.importBackup(doc, report, overwrite: overwrite);
  @override
  void chatsChanged() => _s.chatsChanged();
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
  Future<void>? pendingConsolidation(Chat chat) => _s.pendingConsolidation(chat);
  @override
  bool get humanOn => _s.humanOn;
  @override
  int get humanInboundDebounceMs =>
      _s.human?.settings.inboundDebounceMs ?? 0;
  @override
  void humanOnUser(Chat chat) => _s.humanOnUser(chat);
  @override
  String humanDescribeFor(Chat chat, Msg message, {String? body}) =>
      _s.humanDescribeFor(chat, message, body: body);
  @override
  String stickerMeaning(String id) => _s.stickerMeaning(id);
  @override
  Future<void> onHistoryCompacted(
    Chat chat,
    ModelRef? fallback, {
    AiCancel? cancel,
  }) async {
    if (!_s.humanOn) return;
    await _s.distillMemory(
      chat,
      minNewMessages: 2,
      fallbackModel: fallback,
      cancel: cancel,
    );
  }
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
    if (_s.humanOn) {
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
      append: (text, {required streaming}) =>
          appendPlain(text, streaming: streaming),
      notice: service,
    );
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
  void closeWorkspaceSessions(String chatId) =>
      _s.closeWorkspaceSessions(chatId);

  @override
  Future<ToolResultPart> invokeTool(
      ToolCallPart call, Map<String, HTool> tools) {
    return executeReplyTool(
      call,
      tools,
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
  }) : _startMsgCount = chat.msgs.length;

  final Store store;
  final Chat chat;
  final ConversationRun run;
  @override
  final ReplySink sink;
  final ScheduledTask? task;
  final HumanRunState? humanEnv;
  final StatusKind? restoreStatus;
  final GenerationSend sendCardMsg;
  final int _startMsgCount;

  @override
  bool get isProactive => task != null;

  @override
  Future<AssembledCapabilities> assembleCapabilities() async {
    final switches = store.capabilitySwitches(chat);
    final workspaceTools = switches.workspaceEnabled
        ? await store.wsTools(chat, run)
        : const <HTool>[];
    final canReadWorkspace =
        switches.workspaceEnabled && store.wsFor(chat) != null;
    final transferEnabled = store.human?.settings.transferCards ?? false;
    final sendCard = cards.sendCardTool(
      send: sendCardMsg,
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
    final generationTools = store.generationToolsFor(
      chat,
      send: sendCardMsg,
      cancel: run.token,
    );
    final humanTools = humanEnv != null && switches.humanToolsEnabled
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
      humanEnginePrompt: humanEnv != null
          ? () =>
              store.humanMode.staticEnginePrompt(chat.id)
          : null,
      workspaceTools: workspaceTools,
      workspacePrompt:
          switches.workspaceEnabled ? await store.wsPrompt(chat) : null,
      genPrompt: store.genPromptFor(chat),
      skillTool: store.skillToolFor(chat),
      skillsPrompt: store.skillFragmentFor(chat),
      webTools: switches.webEnabled
          ? buildWebTools(config: store.webConfig, cancel: run.token)
          : const [],
      generationTools: generationTools,
    );
  }

  @override
  List<ChatTurn> decorateTurns(
    List<ChatTurn> turns, {
    required bool hasAnyTools,
  }) {
    if (humanEnv != null) {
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
    required int toolRuns,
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
      toolRuns: toolRuns,
    );
    if (!cancelled && failure == null && delivered > 0 && task == null) {
      _maybeAutoSpeak();
    }
  }

  void _maybeAutoSpeak() {
    final speech = store.speechOrNull;
    if (speech == null) return;
    final prefs = genPrefsFor(
      chat,
      store.aiConfig.settings,
      speech,
      imageGen: store.imageGenOrNull,
    );
    if (!prefs.ttsReady || !prefs.ttsAutoSpeak) return;
    final fresh = chat.msgs
        .skip(_startMsgCount)
        .where((m) => !m.out && !m.service && !m.recalled)
        .toList();
    if (fresh.any((m) => m.kind == MsgKind.music && m.data['voice'] == true)) {
      return;
    }
    final spoken = fresh
        .where((m) => m.kind == MsgKind.text && m.text.trim().isNotEmpty)
        .map((m) => m.text.trim())
        .join('\n');
    if (spoken.isEmpty) return;
    unawaited(_speakQuietly(prefs, spoken, store.aiConfig));
  }
}

Future<void> _speakQuietly(GenPrefs prefs, String text, AiConfig cfg) async {
  try {
    final useApi = prefs.ttsEngine == TtsEngine.api;
    final endpoint = useApi && prefs.ttsBaseUrl.isNotEmpty
        ? TtsEndpoint(
            provider: prefs.ttsEndpoint,
            apiKey: prefs.ttsApiKey,
            settings: cfg.settings,
            gateway: cfg.gateway,
          )
        : null;
    await SpeechService.instance.speak(
      text,
      engine: prefs.ttsEngine,
      endpoint: endpoint,
      voice: prefs.ttsVoice,
      model: prefs.ttsModel,
      speed: prefs.ttsSpeed,
      instructions: prefs.ttsInstructions,
    );
  } catch (_) {
    // Auto-speak is best-effort and must never surface errors after a reply.
  }
}

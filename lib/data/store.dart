import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/perf.dart';
import '../core/theme.dart';
import 'agent/agent_mode.dart';
import 'ai/compaction.dart';
import 'ai/content.dart';
import 'ai/conversation_model.dart';
import 'ai/provider_model.dart';
import 'ai_config.dart';
import 'backup/backup_module.dart';
import 'conversation/chat_controller.dart';
import 'conversation/capability_assembler.dart';
import 'conversation/conversation_history.dart';
import 'conversation/reply_run.dart';
import 'conversation/reply_tool.dart';
import 'conversation/trace_store.dart';
import 'speech_config.dart';
import 'human/companion_conversation.dart';
import 'conversation/generation_tools.dart';
import 'human/hub.dart';
import 'human/notifications.dart';
import 'human/scheduler.dart';
import 'human/sticker_lib.dart';
import 'models.dart';
import 'persona/persona_store.dart';
import 'settings/store_settings.dart';
import 'store_hosts.dart';
import 'skills/skill.dart';
import 'skills/skill_store.dart';
import 'world_book/world_book.dart';
import 'world_book/world_store.dart';
import 'workspace/conversation_workspace.dart';
import 'workspace/workspace.dart';
import 'workspace/workspace_bootstrap.dart';
import 'workspace/workspace_store.dart';
import 'workspace/workspace_tools.dart';

export 'conversation/reply_tool.dart' show HTool;
export 'human/companion_conversation.dart' show cleanBubble, looksLikeTikz, shortId;

/// Single source of truth for chats and settings, and the UI-facing facade.
///
/// The domains below own their state; Store only composes them, supplies the
/// application dependencies and keeps the public API the UI already uses.
class Store extends ChangeNotifier {
  Store._(this._sp);
  final SharedPreferences _sp;
  int _seq = 0;

  late final StoreSettings _settings = StoreSettings(
    prefs: _sp,
    notify: ({bool dataChanged = true}) => bump(dataChanged: dataChanged),
    backupDirty: markBackupDirty,
  );

  late final PersonaStore _personaStore = PersonaStore(
    prefs: _sp,
    chats: () => chats,
    nextId: _id,
    notify: bump,
    backupDirty: markBackupDirty,
    saveChat: saveChat,
  );

  late final TraceStore _traces = TraceStore(nextId: _id, nowMs: () => _nowMs);

  late final ChatController _chat = ChatController(
    prefs: _sp,
    personas: _personaStore,
    settings: _settings,
    traces: _traces,
    skills: skills,
    worldBooks: worldBooks,
    host: StoreChatHost(this),
    nextId: _id,
  );

  /// Humanize layer: settings, memory, stickers, scheduler, wallet, MCP.
  HumanHub? human;

  /// Workspace list and the feature switch. Its own notifier so the file
  /// browser does not rebuild the chat list on every rename.
  late final WorkspaceStore workspace;

  late final _conversationWorkspace = ConversationWorkspace(
    workspace: workspace,
    getStack: () => workspaceStack,
    isCancelled: (chat) => _chat.runs[chat.id]?.cancelled ?? false,
    confirmWrite: (chat, write) async =>
        wsReviewHandler == null ? true : wsReviewHandler!(write, chat),
    scheduleSave: _chat.scheduleSave,
  );

  /// Installed skills and the per-role selection.
  late final SkillStore skills;

  /// World books and the per-persona bindings.
  late final WorldStore worldBooks;

  /// The environment stack, set at startup by main.
  WorkspaceStack? workspaceStack;

  /// Asked before a workspace write lands. Null means a headless reply.
  Future<bool?> Function(WsPendingWrite write, Chat chat)? wsReviewHandler;

  /// Provider list, fallback chain and API keys. Set once at startup.
  AiConfig? _ai;

  /// The voice module, held separately from the AI config.
  SpeechConfig? _speech;

  /// The last node that actually answered, shown as a footer on the reply.
  String? lastServedBy;

  AiConfig get aiConfig => _ai!;
  SpeechConfig get speechConfig => _speech!;
  AiConfig? get aiOrNull => _ai;
  SpeechConfig? get speechOrNull => _speech;
  SharedPreferences get prefs => _sp;

  Timer? _humanTimer;

  late final _backup = BackupCoordinator(StoreBackupHost(this));

  // ------------------------------------------------------------- list access

  List<Chat> get chats => _chat.chats;
  StreamBus get streams => _chat.streams;
  int get maxOrd => _chat.maxOrd;
  List<Chat> get sorted => _chat.sorted;
  int unreadOf(Chat c) => _chat.unreadOf(c);
  int get totalUnread => _chat.totalUnread;
  int get attachBytes => _chat.attachBytes;
  void clearMedia() => _chat.clearMedia();
  List<(Chat, Msg)> searchAll(String q, {Chat? only, bool Function(Msg)? where}) =>
      _chat.searchAll(q, only: only, where: where);
  bool get loadReliable => _chat.loadReliable;

  // ------------------------------------------------------------ settings API

  bool get haptics => _settings.haptics;
  set haptics(bool v) => _settings.haptics = v;
  bool get countMuted => _settings.countMuted;
  set countMuted(bool v) => _settings.countMuted = v;
  bool get dark => _settings.dark;
  set dark(bool v) => _settings.dark = v;
  double get textSize => _settings.textSize;
  set textSize(double v) => _settings.textSize = v;
  double get bubbleRadius => _settings.bubbleRadius;
  set bubbleRadius(double v) => _settings.bubbleRadius = v;
  String get wallpaperPath => _settings.wallpaperPath;
  set wallpaperPath(String v) => _settings.wallpaperPath = v;
  bool get wallpaperBlur => _settings.wallpaperBlur;
  set wallpaperBlur(bool v) => _settings.wallpaperBlur = v;
  int? get wallpaperColor => _settings.wallpaperColor;
  set wallpaperColor(int? v) => _settings.wallpaperColor = v;
  int get wallpaperBubbleGrad => _settings.wallpaperBubbleGrad;
  set wallpaperBubbleGrad(int v) => _settings.wallpaperBubbleGrad = v;
  String? get openId => _settings.openId;
  set openId(String? v) => _settings.openId = v;
  List<String> get recentEmoji => _settings.recentEmoji;
  set recentEmoji(List<String> v) => _settings.recentEmoji = v;
  List<String> get recentSearch => _settings.recentSearch;
  set recentSearch(List<String> v) => _settings.recentSearch = v;
  bool get showThinking => _settings.showThinking;
  set showThinking(bool v) => _settings.showThinking = v;
  bool get showProcessDetails => _settings.showProcessDetails;
  set showProcessDetails(bool v) => _settings.showProcessDetails = v;
  bool get showToolCalls => _settings.showToolCalls;
  set showToolCalls(bool v) => _settings.showToolCalls = v;
  bool get baseToolsEnabled => _settings.baseToolsEnabled;
  set baseToolsEnabled(bool v) => _settings.baseToolsEnabled = v;
  bool get mcpEnabled => _settings.mcpEnabled;
  set mcpEnabled(bool v) => _settings.mcpEnabled = v;
  bool get skillsEnabled => _settings.skillsEnabled;
  set skillsEnabled(bool v) => _settings.skillsEnabled = v;
  bool get agentMode => _settings.agentMode;
  set agentMode(bool v) => _settings.agentMode = v;
  int get agentMaxPass => _settings.agentMaxPass;
  set agentMaxPass(int v) => _settings.agentMaxPass = v;
  bool get onboarded => _settings.onboarded;
  set onboarded(bool v) => _settings.onboarded = v;
  String? get localeTag => _settings.localeTag;
  set localeTag(String? v) => _settings.localeTag = v;
  String get skippedRelease => _settings.skippedRelease;
  set skippedRelease(String v) => _settings.skippedRelease = v;
  Locale? get locale => _settings.locale;

  bool thinkingFor(Chat c) => _settings.thinkingFor(c);
  bool agentFor(Chat c) => _settings.agentFor(c);
  bool showThinkingFor(Chat c) => _settings.showThinkingFor(c);
  bool showToolCallsFor(Chat c) => _settings.showToolCallsFor(c);
  bool humanToolsOn(Chat c) =>
      human != null && human!.settings.enabled && human!.settings.toolsEnabled;
  CapabilitySwitches capabilitySwitches(Chat chat) => CapabilitySwitches(
        baseToolsEnabled: _settings.baseToolsEnabled,
        humanEngineEnabled: humanOn,
        humanToolsEnabled: humanToolsOn(chat),
        workspaceEnabled: workspace.toolsEnabled,
        mcpEnabled: _settings.mcpEnabled,
        skillsEnabled: _settings.skillsEnabled,
      );
  void setHaptics(bool v) => _settings.setHaptics(v);
  void setCountMuted(bool v) => _settings.setCountMuted(v);
  void setShowThinking(bool v) => _settings.setShowThinking(v);
  void setShowProcessDetails(bool v) => _settings.setShowProcessDetails(v);
  void setShowToolCalls(bool v) => _settings.setShowToolCalls(v);
  void setBaseToolsEnabled(bool v) => _settings.setBaseToolsEnabled(v);
  void setMcpEnabled(bool v) => _settings.setMcpEnabled(v);
  void setSkillsEnabled(bool v) => _settings.setSkillsEnabled(v);
  void setAgentMode(bool v) => _settings.setAgentMode(v);
  void setAgentMaxPass(int v) => _settings.setAgentMaxPass(v);
  void setOnboarded(bool v) => _settings.setOnboarded(v);
  void setDark(bool v) => _settings.setDark(v);
  void setTextSize(double v) => _settings.setTextSize(v);
  void setRadius(double v) => _settings.setRadius(v);
  void setWallpaper(String path) => _settings.setWallpaper(path);
  void setWallpaperBlur(bool v) => _settings.setWallpaperBlur(v);
  void setWallpaperBubbleGrad(int index) => _settings.setWallpaperBubbleGrad(index);
  void setWallpaperColor(int? argb) => _settings.setWallpaperColor(argb);
  void setLocale(String? tag) => _settings.setLocale(tag);
  bool isUpdateSkipped(String tag) => _settings.isUpdateSkipped(tag);
  void setSkippedRelease(String tag) => _settings.setSkippedRelease(tag);
  void pushEmoji(String e) => _settings.pushEmoji(e);
  void addRecentSearch(String q) => _settings.addRecentSearch(q);
  void removeRecentSearch(String q) => _settings.removeRecentSearch(q);
  void clearRecentSearch() => _settings.clearRecentSearch();

  // ------------------------------------------------------------ persona API

  List<UserPersona> get personas => _personaStore.personas;
  Map<String, List<String>> get charLocks => _personaStore.charLocks;
  String get userBio => _personaStore.userBio;
  set userBio(String v) => _personaStore.userBio = v;
  UserPersona get activePersona => _personaStore.activePersona;
  UserPersona? get defaultPersona => _personaStore.defaultPersona;
  bool isDefault(String id) => _personaStore.isDefault(id);
  UserPersona personaFor(Chat c) => _personaStore.personaFor(c);
  UserPersona createPersonaCard({String name = '', String description = ''}) =>
      _personaStore.createPersonaCard(name: name, description: description);
  void updatePersonaCard(String id, void Function(UserPersona p) patch) =>
      _personaStore.updatePersonaCard(id, patch);
  UserPersona duplicatePersonaCard(String id) =>
      _personaStore.duplicatePersonaCard(id);
  void deletePersonaCard(String id) => _personaStore.deletePersonaCard(id);
  void selectPersona(String id) => _personaStore.selectPersona(id);
  void toggleDefaultPersona(String id) => _personaStore.toggleDefaultPersona(id);
  void toggleChatLock(Chat c, String id) => _personaStore.toggleChatLock(c, id);
  void toggleCharLock(String charName, String id) =>
      _personaStore.toggleCharLock(charName, id);
  List<UserPersona> lockedTo(String charName) => _personaStore.lockedTo(charName);
  String get userName => _personaStore.userName;
  String get userAvatar => _personaStore.userAvatar;
  void setProfile({String? name, String? bio}) =>
      _personaStore.setProfile(name: name, bio: bio);
  void setAvatar(String path) => _personaStore.setAvatar(path);

  // --------------------------------------------------------------- lifecycle

  static Future<Store> load({String? dbPath}) async {
    final s = Store._(await SharedPreferences.getInstance());
    s._settings.load();
    s._personaStore.load();
    s.human = await HumanHub.load(s._sp);
    s.workspace = await WorkspaceStore.load(s._sp);
    s.skills = await SkillStore.load(s._sp);
    s.worldBooks = await WorldStore.load(s._sp);
    await s._chat.loadChats(dbPath: dbPath);
    s._backup.load();
    s._backup.watchHumanForBackup();
    s.attachSpeech(SpeechConfig.fromPrefs(s._sp));
    themeCtl.setDark(s.dark, animate: false);
    return s;
  }

  static Store of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<StoreScope>()!.notifier!;
  static Store read(BuildContext c) =>
      (c.getElementForInheritedWidgetOfExactType<StoreScope>()!.widget as StoreScope)
          .notifier!;

  void attachSpeech(SpeechConfig config) {
    _speech?.removeListener(_onSpeechChanged);
    _speech = config;
    config.addListener(_onSpeechChanged);
  }

  void attachAi(AiConfig config) {
    _ai?.removeListener(_onAiChanged);
    _ai = config;
    config.addListener(_onAiChanged);
  }

  void _onAiChanged() => bump();
  void _onSpeechChanged() => bump();

  void startHuman() {
    final hh = human;
    if (hh == null || _humanTimer != null) return;
    hh.onNotify = (chatId, msgId, title, body) =>
        unawaited(Notifier.instance.show(msgId, title, body));
    hh.onCancelNotify = (msgId) => unawaited(Notifier.instance.cancel(msgId));
    unawaited(hh.mcp.refresh(hh.mcpServers).then((_) => hh.changed()));
    _humanTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      humanTick();
      unawaited(_backup.tick());
    });
    unawaited(humanTick());
  }

  Future<void> shutdownForReplace() async {
    _humanTimer?.cancel();
    _humanTimer = null;
    await _backup.waitForWrites();
    await _chat.shutdownForReplace();
  }

  // ---------------------------------------------------------------- messages

  String _id() => '${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
  int get _nowMs => DateTime.now().millisecondsSinceEpoch;

  Chat createChat(String name, String prompt, {String bio = '', String greeting = '', String emoji = '', String examples = '', String avatarPath = '', int? color, String modelProvider = '', String modelId = '', bool modelFallback = true, bool? thinking, bool? agent, bool? processDetails, bool? showToolCalls, bool clingy = false, int clingySilentMin = 90, bool clingyCap = false, int clingyMax = 3, bool clingyQuietOn = false, int clingyQuietStart = 1320, int clingyQuietEnd = 480, bool clingyUrgent = false, bool clingyUrgentCap = true, int clingyUrgentMax = 1, List<String>? skillIds, List<String>? worldBookIds, bool imageEnabled = false, String imageProvider = '', String imageModel = '', String imageSize = '', bool ttsEnabled = false, TtsEngine? ttsEngine, String ttsBaseUrl = '', String ttsModel = '', String ttsVoice = '', bool ttsAutoSpeak = false}) =>
      _chat.createChat(name, prompt, bio: bio, greeting: greeting, emoji: emoji, examples: examples, avatarPath: avatarPath, color: color, modelProvider: modelProvider, modelId: modelId, modelFallback: modelFallback, thinking: thinking, agent: agent, processDetails: processDetails, showToolCalls: showToolCalls, clingy: clingy, clingySilentMin: clingySilentMin, clingyCap: clingyCap, clingyMax: clingyMax, clingyQuietOn: clingyQuietOn, clingyQuietStart: clingyQuietStart, clingyQuietEnd: clingyQuietEnd, clingyUrgent: clingyUrgent, clingyUrgentCap: clingyUrgentCap, clingyUrgentMax: clingyUrgentMax, skillIds: skillIds, worldBookIds: worldBookIds, imageEnabled: imageEnabled, imageProvider: imageProvider, imageModel: imageModel, imageSize: imageSize, ttsEnabled: ttsEnabled, ttsEngine: ttsEngine, ttsBaseUrl: ttsBaseUrl, ttsModel: ttsModel, ttsVoice: ttsVoice, ttsAutoSpeak: ttsAutoSpeak);

  void editPersona(Chat c, String name, String prompt, {String? bio, String? greeting, String? emoji, String? examples, String? avatarPath, int? color, String? modelProvider, String? modelId, bool? modelFallback, bool? thinking, bool? agent, bool? processDetails, bool? showToolCalls, bool? clingy, int? clingySilentMin, bool? clingyCap, int? clingyMax, bool? clingyQuietOn, int? clingyQuietStart, int? clingyQuietEnd, bool? clingyUrgent, bool? clingyUrgentCap, int? clingyUrgentMax, List<String>? skillIds, List<String>? worldBookIds, bool clearSkillIds = false}) =>
      _chat.editPersona(c, name, prompt, bio: bio, greeting: greeting, emoji: emoji, examples: examples, avatarPath: avatarPath, color: color, modelProvider: modelProvider, modelId: modelId, modelFallback: modelFallback, thinking: thinking, agent: agent, processDetails: processDetails, showToolCalls: showToolCalls, clingy: clingy, clingySilentMin: clingySilentMin, clingyCap: clingyCap, clingyMax: clingyMax, clingyQuietOn: clingyQuietOn, clingyQuietStart: clingyQuietStart, clingyQuietEnd: clingyQuietEnd, clingyUrgent: clingyUrgent, clingyUrgentCap: clingyUrgentCap, clingyUrgentMax: clingyUrgentMax, skillIds: skillIds, worldBookIds: worldBookIds, clearSkillIds: clearSkillIds);

  void setPersonaSkills(Chat c, List<String>? ids) =>
      _chat.setPersonaSkills(c, ids);

  void setPersonaGen(Chat c, {required bool imageEnabled, required String imageProvider, required String imageModel, required String imageSize, required bool ttsEnabled, required TtsEngine? ttsEngine, required String ttsBaseUrl, required String ttsModel, required String ttsVoice, required bool ttsAutoSpeak}) =>
      _chat.setPersonaGen(c, imageEnabled: imageEnabled, imageProvider: imageProvider, imageModel: imageModel, imageSize: imageSize, ttsEnabled: ttsEnabled, ttsEngine: ttsEngine, ttsBaseUrl: ttsBaseUrl, ttsModel: ttsModel, ttsVoice: ttsVoice, ttsAutoSpeak: ttsAutoSpeak);

  void deleteChat(Chat c) => _chat.deleteChat(c);
  void clearHistory(Chat c) => _chat.clearHistory(c);
  void deleteMsg(Chat c, Msg m) => _chat.deleteMsg(c, m);
  void canvasRenderFailed(Chat c, Msg m, String error) =>
      _chat.canvasRenderFailed(c, m, error);
  void togglePin(Chat c) => _chat.togglePin(c);
  void toggleMute(Chat c) => _chat.toggleMute(c);
  void clearAll() => _chat.clearAll();
  Msg addOut(Chat c, {String text = '', MsgKind kind = MsgKind.text, Map<String, dynamic>? data, String? reply}) =>
      _chat.addOut(c, text: text, kind: kind, data: data, reply: reply);
  void send(Chat c, String text, {String? reply, MsgKind kind = MsgKind.text, Map<String, dynamic>? data}) =>
      _chat.send(c, text, reply: reply, kind: kind, data: data);
  void sendBatch(Chat c, List<({MsgKind kind, Map<String, dynamic> data, String text})> items, {String? reply}) =>
      _chat.sendBatch(c, items, reply: reply);
  void retry(Chat c, Msg m) => _chat.retry(c, m);
  void votePoll(Chat c, Msg m, int idx) => _chat.votePoll(c, m, idx);
  void setAskCustom(Chat c, Msg m, String text) => _chat.setAskCustom(c, m, text);
  bool submitAskPoll(Chat c, Msg m) => _chat.submitAskPoll(c, m);
  void skipAskPoll(Chat c, Msg m) => _chat.skipAskPoll(c, m);
  void regenerate(Chat c) => _chat.regenerate(c);
  bool busy(Chat c) => _chat.busy(c);
  void stop(Chat c) => _chat.stop(c);

  @visibleForTesting
  ConversationRun? debugActiveRun(Chat c) => _chat.runs[c.id];

  @visibleForTesting
  void debugSetActiveRun(Chat c, ConversationRun? run) {
    if (run == null) {
      _chat.runs.remove(c.id);
    } else {
      _chat.runs[c.id] = run;
    }
  }

  void saveChat(Chat c) => _chat.saveChat(c);
  void setChatWallpaper(Chat c, String? path) => _chat.setChatWallpaper(c, path);
  void chatsChanged() => _chat.chatsChanged();
  void savePersonas() => _personaStore.savePersonas();
  void listenChat(Chat c) => _chat.listenChat(c);
  void unlistenChat(Chat c) => _chat.unlistenChat(c);

  void sendGift(Chat c, {required String itemId, required String title, required String effect}) {
    switch (itemId) {
      case 'affection':
        c.human.adjust(affection: 10, reason: 'shop');
      case 'energy':
        c.human.adjust(energy: 30, reason: 'shop');
      case 'mood':
        c.human.adjust(mood: 20, reason: 'shop');
      case 'apology':
        if (human != null) human!.settings.annoyScore = 1;
    }
    c.touch();
    human?.changed();
    if (humanOn) humanInterrupt(c);
    addOut(c, kind: MsgKind.gift, data: {'item': itemId, 'title': title, 'effect': effect});
    _chat.replyTo(c);
  }

  // ------------------------------------------------------------- trace/ask

  void traceThinking(Chat c, String delta) => _traces.traceThinking(c, delta);
  void endThinking(Chat c) => _traces.endThinking(c);
  Msg traceTool(Chat c, ToolCallPart call, {String mcp = ''}) =>
      _traces.traceTool(c, call, mcp: mcp);
  void endTool(Chat c, Msg row, {required String result, required bool isError}) =>
      _traces.endTool(c, row, result: result, isError: isError);
  void cancelAskForChat(String chatId) => _chat.cancelAskForChat(chatId);

  // -------------------------------------------------------------- companion

  late final _companion = CompanionConversation(
    hub: () => human,
    chats: () => chats,
    latestChat: () => sorted.firstOrNull,
    activeRuns: _chat.runs,
    nextId: _id,
    openChatId: () => openId,
    hapticsEnabled: () => haptics,
    advance: _chat.publicAdvance,
    save: _chat.save,
    service: _chat.service,
    describe: (Msg m) => describeConversationMessage(m, stickerMeaning: stickerMeaning),
    systemPrompt: _chat.systemPrompt,
    history: _chat.historyFor,
    preparedHistory: _chat.preparedHistory,
    compact: _chat.compact,
    modelFor: (Chat chat, {bool trackServing = true}) =>
        _chat.modelFor(chat, trackServing: trackServing),
    thinkingFor: showThinkingFor,
    capabilitySwitches: capabilitySwitches,
    skillPrompt: skillFragmentFor,
    maxPasses: () => agentMaxPass,
    canSeeImages: canSeeImages,
    traceThinking: traceThinking,
    endThinking: endThinking,
    workspaceTools: wsTools,
    workspacePrompt: wsPrompt,
    workspaceReadBytes: wsReadBytes,
    closeWorkspaceSessions: (chatId) =>
        unawaited(_conversationWorkspace.closeExecSessions(chatId)),
    skillToolFor: _chat.skillToolFor,
    genTools: generationToolsFor,
    executeTool: _chat.executeTool,
    waitForPoll: _traces.waitForPoll,
    cancelAskForChat: cancelAskForChat,
    worldBooks: worldBooks,
  );

  bool get humanOn => _companion.humanOn;
  void humanInterrupt(Chat chat) => _companion.humanInterrupt(chat);
  void humanOnUser(Chat chat, String text) => _companion.humanOnUser(chat, text);
  String humanDescribe(Msg message) => _companion.humanDescribe(message);
  String humanDescribeFor(Chat chat, Msg message) =>
      _companion.humanDescribe(message, hasAnyTools: !capabilitySwitches(chat).allOff);
  Msg humanSay(Chat chat, String text, {MsgKind kind = MsgKind.text, Map<String, dynamic>? data, String? reply, bool proactive = false}) =>
      _companion.humanSay(chat, text, kind: kind, data: data, reply: reply, proactive: proactive);
  void humanEdit(Chat chat, Msg message, String text) => _companion.humanEdit(chat, message, text);
  void humanPin(Chat chat, Msg message, [bool? on]) => _companion.humanPin(chat, message, on);
  void humanAcceptTransfer(Chat chat, Msg message, {bool accept = true}) =>
      _companion.humanAcceptTransfer(chat, message, accept: accept);
  Future<bool> humanReply(Chat chat, {ScheduledTask? task}) =>
      _companion.humanReply(chat, task: task);
  Future<void> humanTick() => _companion.humanTick();
  Future<void> triggerTaskNow(String id) => _companion.triggerTaskNow(id);
  Future<void> runDueHeadless() => _companion.runDueHeadless();
  Future<void> runClingyHeadless() => _companion.runClingyHeadless();

  String stickerMeaning(String id) {
    final sticker = human?.stickers.byId(id);
    if (sticker == null || sticker.kind == StickerKind.emoji) return '';
    final emotion = sticker.emotion.isEmpty ? '?' : sticker.emotion;
    return ' means $emotion${sticker.tags.isEmpty ? '' : ' (${sticker.tags.take(4).join('/')})'}';
  }

  // -------------------------------------------------------------- workspace

  Workspace? wsFor(Chat chat) => _conversationWorkspace.forChat(chat);
  bool wsActive(Chat chat) => _conversationWorkspace.active(chat);
  Future<WsContext?> wsContext(Chat chat, {Workspace? w}) =>
      _conversationWorkspace.context(chat, w: w);
  Future<String?> wsPrompt(Chat chat) => _conversationWorkspace.prompt(chat);
  String wsSummary(Chat chat) => _conversationWorkspace.summary(chat);
  int wsLocalToolCount(Chat chat) => _conversationWorkspace.localToolCount(chat);
  bool wsAvailable(String name) => _conversationWorkspace.available(name);

  void closeWorkspaceSessions(String chatId) =>
      unawaited(_conversationWorkspace.closeExecSessions(chatId));

  Future<List<HTool>> wsTools(Chat chat, [ConversationRun? run]) =>
      _conversationWorkspace.tools(
        chat,
        onMeta: run == null
            ? null
            : (meta) {
                final row = run.toolRow;
                if (row == null) return;
                row.data['ws'] = meta.toJson();
                chat.touch();
                _chat.scheduleSave();
              },
      );
  Future<Uint8List> wsReadBytes(Chat chat, String path) =>
      _conversationWorkspace.readBytes(chat, path);

  // ------------------------------------------------------------ chain/model

  List<ChainNode> chainFor(Chat chat) => _chat.chainFor(chat);

  /// Writes into the first provider and the first chain node, so the old
  /// single endpoint editor keeps working against the chain model.
  void setSetting({String? base, String? key, String? mdl}) {
    final cfg = _ai;
    if (cfg == null) return;
    final provider = cfg.settings.providers.firstOrNull;
    if (provider == null) return;

    if (base != null) {
      cfg.patchProvider(provider.id,
          (p) => p.baseUrl = base.trim().isEmpty ? 'https://api.openai.com/v1' : base.trim());
    }
    if (key != null) cfg.saveApiKey(provider.id, key);
    if (mdl != null) {
      final id = mdl.trim().isEmpty ? 'gpt-4o-mini' : mdl.trim();
      ChainNode? node;
      for (final n in activeChain(cfg.settings)) {
        if (n.providerId == provider.id) {
          node = n;
          break;
        }
      }
      if (node != null) cfg.removeChainNode(node.id);
      cfg.addChainNode(provider.id, id);
    }
    notifyListeners();
  }

  List<HTool> generationToolsFor(Chat chat, {required Future<Msg?> Function(String text, {MsgKind kind, Map<String, dynamic>? data}) send, AiCancel? cancel}) =>
      generationTools(chat, cfg: _ai, voice: _speech, send: send, cancel: cancel);

  bool canSeeImages(Chat chat) {
    final config = _ai;
    return config != null && chainCaps(config.settings, chainFor(chat)).vision;
  }

  WorldContext worldContextFor(Chat c, {List<String>? recentMessages}) =>
      _chat.worldContextFor(c, recentMessages: recentMessages);
  String worldEditableBlock(Chat c) => _chat.worldEditableBlock(c);
  List<String> worldHistoryText(Chat c, {int max = 40}) =>
      _chat.worldHistoryText(c, max: max);
  List<Skill> skillsFor(Chat c) => _chat.skillsFor(c);
  String skillFragmentFor(Chat c) => _chat.skillFragmentFor(c);
  HTool? skillToolFor(Chat c) => _chat.skillToolFor(c);
  Future<CompactionReport> compactForTest(Chat chat) => _chat.compactForTest(chat);

  AgentMode agentModeFor(Chat chat, ConversationRun run) => AgentMode(
        clock: () => (
          nowMs: _nowMs,
          lastUserAt: chat.human.lastUserAt,
          lastAiAt: chat.human.lastAiAt
        ),
        askPoll: (question, options, {required multi}) {
          final message = Msg(
            id: _id(),
            out: false,
            text: '',
            time: _nowMs,
            kind: MsgKind.poll,
            data: {
              'q': question,
              'opts': options,
              'votes': List<int>.filled(options.length, 0),
              'mine': <int>[],
              'multi': multi,
              'quiz': false,
              'anon': true,
              'ask': true,
              'closed': false,
            },
          );
          chat.msgs.add(message);
          chat.touch();
          return _traces.waitForPoll(chat, message, run);
        },
        fetchPage: (url, {required headers}) async {
          final response = await http.get(url, headers: headers);
          return (statusCode: response.statusCode, body: response.body);
        },
        mcpTools: () {
          final hub = human;
          if (hub == null) return const [];
          return [
            for (final tool in hub.mcp.tools)
              AgentMcpTool(
                key: tool.key,
                serverId: tool.serverId,
                serverName: tool.serverName,
                description: tool.description,
                schema: tool.schema,
                run: (args) => hub.mcp.call(tool, args),
              )
          ];
        },
        mcpServers: () {
          final hub = human;
          if (hub == null) return const [];
          return [
            for (final server in hub.mcpServers)
              AgentMcpServerInfo(
                id: server.id,
                name: server.name,
                enabled: server.enabled,
                error: hub.mcp.errors[server.id],
              )
          ];
        },
        mcpPermission: (tool, {required external}) {
          final hub = human;
          return hub == null ? null : hub.permFor(tool, external: external);
        },
        mcpApproval: (tool, args) async {
          final handler = human?.askHandler;
          return handler == null ? false : handler(tool, args);
        },
      );

  // ---------------------------------------------------------------- backups

  void markBackupDirty() => _backup.markDirty();

  AutoBackup get autoBackup => _backup.autoBackup;
  set autoBackup(AutoBackup policy) => _backup.autoBackup = policy;

  Future<void> setAutoBackup({String? mode, int? intervalMin, int? windowStart, int? windowEnd}) =>
      _backup.setAutoBackup(mode: mode, intervalMin: intervalMin, windowStart: windowStart, windowEnd: windowEnd);
  Future<void> backupNow() => _backup.backupNow();
  @visibleForTesting
  Future<void> debugAutoBackupTick(DateTime now) => _backup.debugAutoBackupTick(now);
  Future<Uint8List?> readAutoBackup() => _backup.readAutoBackup();
  Future<Uint8List?> readFullBackup() => _backup.readFullBackup();
  Future<bool> hasFullBackupFile() => _backup.hasFullBackupFile();
  Future<bool> hasAutoBackupFile() => _backup.hasAutoBackupFile();
  @visibleForTesting
  set debugBackupSink(BackupSink? sink) => _backup.debugBackupSink = sink;
  @visibleForTesting
  set debugFullBackupSink(FullBackupSink? sink) => _backup.debugFullBackupSink = sink;
  @visibleForTesting
  set debugBackupDocsDir(Directory? dir) => _backup.debugBackupDocsDir = dir;
  @visibleForTesting
  Directory? get debugBackupDocsDir => _backup.debugBackupDocsDir;
  Future<Uint8List> exportBackupArchive() => _backup.exportBackupArchive();
  Future<BackupReport> importBackupArchive(List<int> bytes, {required bool overwrite}) =>
      _backup.importBackupArchive(bytes, overwrite: overwrite);
  RemoteConfig get remoteBackup => _backup.remoteBackup;
  set remoteBackup(RemoteConfig config) => _backup.remoteBackup = config;
  Future<void> setRemoteBackup(RemoteConfig config) => _backup.setRemoteBackup(config);
  Future<RemoteResult> testRemoteBackup() => _backup.testRemoteBackup();
  Future<void> backupToRemoteNow() => _backup.backupToRemoteNow();
  Future<List<RemoteEntry>> listRemoteBackups() => _backup.listRemoteBackups();
  Future<BackupReport> restoreFromRemote(String name, {required bool overwrite}) =>
      _backup.restoreFromRemote(name, overwrite: overwrite);
  String exportBackupString() => _backup.exportBackupString();
  BackupReport importBackupString(String raw, {required bool overwrite}) =>
      _backup.importBackupString(raw, overwrite: overwrite);

  void bump({bool dataChanged = true}) {
    if (dataChanged) markBackupDirty();
    notifyListeners();
  }
}

class StoreScope extends InheritedNotifier<Store> {
  const StoreScope({super.key, required Store store, required super.child})
      : super(notifier: store);
}

extension StoreX on BuildContext {
  Store get store => Store.of(this);
}

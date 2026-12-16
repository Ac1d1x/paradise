import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/perf.dart';
import '../core/theme.dart' show avatarColorCount, themeCtl;
import 'ai/compaction.dart';
import 'ai/conversation_model.dart';
import 'ai/schema.dart';
import 'ai_config.dart';
import 'backup/backup_module.dart';
import 'conversation/capability_assembler.dart';
import 'conversation/chat_controller.dart';
import 'conversation/chat_host.dart' show GenerationSend;
import 'conversation/conversation_history.dart';
import 'conversation/generation_tools.dart';
import 'conversation/reply_run.dart';
import 'conversation/reply_tool.dart';
import 'conversation/trace_store.dart';
import 'daily_consolidation.dart';
import 'gen_prefs.dart';
import 'human/engine/memory_distiller.dart';
import 'human/engine/proactive_engine.dart';
import 'human/engine/proactive_queue.dart' show ScheduledTask;
import 'human/hub.dart';
import 'human/human_mode.dart';
import 'human/notifications.dart';
import 'human/sticker_lib.dart';
import 'image_gen_config.dart';
import 'models.dart';
import 'persona/persona_store.dart';
import 'settings/store_settings.dart';
import 'skills/skill.dart';
import 'skills/skill_store.dart';
import 'speech_config.dart';
import 'store_hosts.dart';
import 'tool_center.dart';
import 'web/web_config.dart';
import 'world_book/world_book.dart';
import 'world_book/world_store.dart';
import 'workspace/conversation_workspace.dart';
import 'workspace/workspace.dart';
import 'workspace/workspace_bootstrap.dart';
import 'workspace/workspace_store.dart';
import 'workspace/workspace_tools.dart';

export 'conversation/card_tool.dart' show looksLikeTikz;
export 'conversation/reply_tool.dart' show HTool, ToolPerm, permOf;
export 'human/engine/human_pacing.dart' show cleanBubble, shortId;

/// Single source of truth for chats and settings, and the UI-facing facade.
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

  /// Humanize layer: settings, memory, stickers, proactive schedule.
  HumanHub? human;

  /// Global tool permissions, interactive approval, MCP servers & tool log.
  late final ToolCenter tools;

  /// Workspace list and feature switch.
  late final WorkspaceStore workspace;

  late final _conversationWorkspace = ConversationWorkspace(
    workspace: workspace,
    getStack: () => workspaceStack,
    isCancelled: (chat) => _chat.runs[chat.id]?.cancelled ?? false,
    confirmWrite: (chat, write) async => wsReviewHandler == null ? true : wsReviewHandler!(write, chat),
    scheduleSave: _chat.scheduleSave,
  );

  late final SkillStore skills;
  late final WorldStore worldBooks;
  late final WebConfig webConfig = WebConfig.fromPrefs(_sp);
  WorkspaceStack? workspaceStack;
  Future<bool?> Function(WsPendingWrite write, Chat chat)? wsReviewHandler;

  AiConfig? _ai;
  SpeechConfig? _speech;
  ImageGenConfig? _imageGen;
  String? lastServedBy;

  AiConfig get aiConfig => _ai!;
  SpeechConfig get speechConfig => _speech!;
  ImageGenConfig get imageGenConfig => _imageGen!;
  AiConfig? get aiOrNull => _ai;
  SpeechConfig? get speechOrNull => _speech;
  ImageGenConfig? get imageGenOrNull => _imageGen;
  SharedPreferences get prefs => _sp;

  Timer? _humanTimer;

  late final _backup = BackupCoordinator(StoreBackupHost(this));

  late final HumanModePlugin humanMode = HumanModePlugin(
    hub: () => human,
    nowMs: () => _nowMs,
    nextId: _id,
    openChatId: () => openId,
    hapticsEnabled: () => haptics,
    advance: _chat.runner.advance,
    service: _chat.runner.service,
    describe: (Msg m) => describeConversationMessage(m, stickerMeaning: stickerMeaning),
  );
  late final MemoryDistiller memoryDistiller = MemoryDistiller(nowMs: () => _nowMs);
  late final DailyConsolidator _daily = DailyConsolidator(prefs: _sp, nowMs: () => _nowMs, ai: () => _ai, compactionSettings: () => compaction, humanOn: () => humanOn, memory: () => human?.memory, distiller: memoryDistiller, chats: () => chats, isBusy: busy, leadModelFor: _chat.context.leadModelFor, uncompactedSlice: _chat.context.uncompactedSliceFor, compactChat: (c, fb) async => await _chat.context.compact(c, fb) != null, distillChat: (c, fb) async => (await distillMemory(c, minNewMessages: DailyConsolidator.minDistillMessages, minNewChars: DailyConsolidator.minDistillChars, fallbackModel: fb)).updated);

  late final ProactiveEngine _proactive = ProactiveEngine(
    hub: () => human,
    chats: () => chats,
    activeRuns: _chat.runs,
    nowMs: () => _nowMs,
    reply: (chat, task) => _chat.runner.replyTo(chat, trigger: task),
  );

  // ------------------------------------------------------------- list access

  List<Chat> get chats => _chat.chats;
  StreamBus get streams => _chat.streams;
  int get maxOrd => _chat.maxOrd;
  List<Chat> get sorted => _chat.sorted;
  int unreadOf(Chat c) => _chat.unreadOf(c);
  int get totalUnread => _chat.totalUnread;
  int get attachBytes => _chat.attachBytes;
  void clearMedia() => _chat.clearMedia();
  List<(Chat, Msg)> searchAll(String q, {Chat? only, bool Function(Msg)? where}) => _chat.searchAll(q, only: only, where: where);
  bool get loadReliable => _chat.loadReliable && worldBooks.loadReliable;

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
  int get agentMaxPass => _settings.agentMaxPass;
  set agentMaxPass(int v) => _settings.agentMaxPass = v;
  bool get stripMarkdownInCharacterMode => _settings.stripMarkdownInCharacterMode;
  int get historyImages => _settings.historyImages;
  CompactionSettings get compaction => _settings.compaction;
  bool get onboarded => _settings.onboarded;
  set onboarded(bool v) => _settings.onboarded = v;
  String? get localeTag => _settings.localeTag;
  set localeTag(String? v) => _settings.localeTag = v;
  String get skippedRelease => _settings.skippedRelease;
  set skippedRelease(String v) => _settings.skippedRelease = v;
  Locale? get locale => _settings.locale;

  bool showThinkingFor(Chat c) => _settings.showThinkingFor(c);
  bool showToolCallsFor(Chat c) => _settings.showToolCallsFor(c);
  bool humanToolsOn(Chat c) => human != null && human!.settings.enabled && human!.settings.toolsEnabled;
  CapabilitySwitches capabilitySwitches(Chat chat) => CapabilitySwitches(
        baseToolsEnabled: _settings.baseToolsEnabled,
        humanEngineEnabled: humanOn,
        humanToolsEnabled: humanToolsOn(chat),
        workspaceEnabled: workspace.toolsEnabled,
        mcpEnabled: _settings.mcpEnabled,
        skillsEnabled: _settings.skillsEnabled,
        webEnabled: webConfig.enabled,
      );

  bool humanHasAnyTool(Chat chat) {
    final switches = capabilitySwitches(chat);
    if (switches.baseToolsEnabled || switches.webEnabled) return true;
    if (switches.humanEngineEnabled && switches.humanToolsEnabled && (human?.settings.proactive ?? false)) return true;
    if (switches.workspaceEnabled && _conversationWorkspace.forChat(chat) != null) return true;
    if (switches.mcpEnabled && tools.mcpServers.any((s) => s.enabled)) return true;
    if (switches.skillsEnabled && _chat.context.skillToolFor(chat) != null) return true;
    final cfg = _ai;
    final voice = _speech;
    if (cfg != null && voice != null) {
      final prefs = genPrefsFor(chat, cfg.settings, voice, imageGen: _imageGen);
      if (prefs.imageReady || prefs.ttsReady) return true;
    }
    return false;
  }

  void setHaptics(bool v) => _settings.setHaptics(v);
  void setCountMuted(bool v) => _settings.setCountMuted(v);
  void setShowThinking(bool v) => _settings.setShowThinking(v);
  void setShowProcessDetails(bool v) => _settings.setShowProcessDetails(v);
  void setShowToolCalls(bool v) => _settings.setShowToolCalls(v);
  void setBaseToolsEnabled(bool v) => _settings.setBaseToolsEnabled(v);
  void setMcpEnabled(bool v) => _settings.setMcpEnabled(v);
  void setSkillsEnabled(bool v) => _settings.setSkillsEnabled(v);
  void setAgentMaxPass(int v) => _settings.setAgentMaxPass(v);
  void setStripMarkdownInCharacterMode(bool v) => _settings.setStripMarkdownInCharacterMode(v);
  void setHistoryImages(int v) => _settings.setHistoryImages(v);
  void setCompaction(CompactionSettings v) => _settings.setCompaction(v);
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
  UserPersona createPersonaCard({String name = '', String description = ''}) => _personaStore.createPersonaCard(name: name, description: description);
  void updatePersonaCard(String id, void Function(UserPersona p) patch) => _personaStore.updatePersonaCard(id, patch);
  UserPersona duplicatePersonaCard(String id) => _personaStore.duplicatePersonaCard(id);
  void deletePersonaCard(String id) => _personaStore.deletePersonaCard(id);
  void selectPersona(String id) => _personaStore.selectPersona(id);
  void toggleDefaultPersona(String id) => _personaStore.toggleDefaultPersona(id);
  void toggleChatLock(Chat c, String id) => _personaStore.toggleChatLock(c, id);
  void toggleCharLock(String charName, String id) => _personaStore.toggleCharLock(charName, id);
  List<UserPersona> lockedTo(String charName) => _personaStore.lockedTo(charName);
  String get userName => _personaStore.userName;
  String get userAvatar => _personaStore.userAvatar;
  void setProfile({String? name, String? bio}) => _personaStore.setProfile(name: name, bio: bio);
  void setAvatar(String path) => _personaStore.setAvatar(path);

  // --------------------------------------------------------------- lifecycle

  static Future<Store> load({String? dbPath}) async {
    final s = Store._(await SharedPreferences.getInstance());
    s._settings.load();
    s._personaStore.load();
    s.tools = ToolCenter.load(s._sp);
    s.human = await HumanHub.load(s._sp);
    s.workspace = await WorkspaceStore.load(s._sp);
    s.skills = await SkillStore.load(s._sp);
    s.worldBooks = await WorldStore.load(s._sp);
    await s._chat.loadChats(dbPath: dbPath);
    s._backup.load();
    s._backup.watchHumanForBackup();
    s.worldBooks.addListener(s.markBackupDirty);
    s.skills.addListener(s.markBackupDirty);
    s.attachSpeech(SpeechConfig.fromPrefs(s._sp));
    s.attachImageGen(ImageGenConfig.fromPrefs(s._sp));
    themeCtl.setDark(s.dark, animate: false);
    return s;
  }

  static Store of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<StoreScope>()!.notifier!;
  static Store read(BuildContext c) => (c.getElementForInheritedWidgetOfExactType<StoreScope>()!.widget as StoreScope).notifier!;

  void attachSpeech(SpeechConfig config) {
    _speech?.removeListener(_onSpeechChanged);
    _speech = config;
    config.addListener(_onSpeechChanged);
  }

  void attachImageGen(ImageGenConfig config) {
    _imageGen?.removeListener(_onImageGenChanged);
    _imageGen = config;
    config.addListener(_onImageGenChanged);
  }

  void attachAi(AiConfig config) {
    _ai?.removeListener(_onAiChanged);
    _ai = config;
    config.addListener(_onAiChanged);
  }

  void _onAiChanged() => bump();
  void _onSpeechChanged() => bump();
  void _onImageGenChanged() => bump();

  void startHuman() {
    final hh = human;
    if (hh == null || _humanTimer != null) return;
    hh.onNotify = (chatId, msgId, title, body) => unawaited(Notifier.instance.show(msgId, title, body, payload: chatId));
    hh.onCancelNotify = (msgId) => unawaited(Notifier.instance.cancel(msgId));
    unawaited(tools.refreshMcp());
    unawaited(ForegroundLease.touch(nowMs: _nowMs));
    _humanTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_foreground) unawaited(ForegroundLease.touch(nowMs: _nowMs));
      humanTick();
      unawaited(_backup.tick());
    });
    unawaited(humanTick());
  }

  bool _foreground = true;
  void setForeground(bool value) {
    _foreground = value;
    humanMode.setForeground(value);
    if (value) {
      unawaited(ForegroundLease.touch(nowMs: _nowMs));
      unawaited(humanTick());
      unawaited(runDailyConsolidation());
    } else {
      unawaited(ForegroundLease.clear());
      unawaited(flush());
    }
  }

  Future<void> flush() => _chat.flush();
  Future<void> shutdownForReplace() async {
    _humanTimer?.cancel();
    _humanTimer = null;
    await ForegroundLease.clear();
    await _backup.waitForWrites();
    await _chat.shutdownForReplace();
  }

  // ---------------------------------------------------------------- messages

  String _id() => '${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
  int get _nowMs => DateTime.now().millisecondsSinceEpoch;
  int get nowMs => _nowMs;

  Chat createChat(String name, String prompt,
          {String bio = '',
          String greeting = '',
          String emoji = '',
          String examples = '',
          String avatarPath = '',
          int? color,
          String modelProvider = '',
          String modelId = '',
          bool modelFallback = true,
          ReasoningEffort? modelReasoning,
          bool? thinking, bool? processDetails, bool? showToolCalls,
          ProactiveFreq proactiveFreq = ProactiveFreq.off,
          List<String>? skillIds, List<String>? worldBookIds,
          bool imageEnabled = false, String imageProvider = '', String imageModel = '', String imageSize = '',
          bool ttsEnabled = false, TtsEngine? ttsEngine, String ttsBaseUrl = '', String ttsModel = '', String ttsVoice = '', bool ttsAutoSpeak = false}) =>
      _chat.addChat(Persona(
          name: name,
          prompt: prompt,
          color: color ?? name.hashCode.abs() % avatarColorCount,
          bio: bio,
          greeting: greeting,
          emoji: emoji,
          examples: examples,
          avatarPath: avatarPath,
          modelProvider: modelProvider,
          modelId: modelId,
          modelFallback: modelFallback,
          modelReasoning: modelReasoning,
          thinking: thinking,
          processDetails: processDetails,
          showToolCalls: showToolCalls,
          proactiveFreq: proactiveFreq,
          skillIds: skillIds,
          worldBookIds: worldBookIds,
          imageEnabled: imageEnabled,
          imageProvider: imageProvider,
          imageModel: imageModel,
          imageSize: imageSize,
          ttsEnabled: ttsEnabled,
          ttsEngine: ttsEngine,
          ttsBaseUrl: ttsBaseUrl,
          ttsModel: ttsModel,
          ttsVoice: ttsVoice,
          ttsAutoSpeak: ttsAutoSpeak));

  static const _keep = Object();
  void editPersona(Chat c, String name, String prompt, {String? bio, String? greeting, String? emoji, String? examples, String? avatarPath, int? color, String? modelProvider, String? modelId, bool? modelFallback, Object? modelReasoning = _keep, Object? thinking = _keep, Object? processDetails = _keep, Object? showToolCalls = _keep, ProactiveFreq? proactiveFreq, List<String>? skillIds, List<String>? worldBookIds, bool clearSkillIds = false}) => _chat.updatePersona(c, (p) {
        p
          ..name = name
          ..prompt = prompt
          ..bio = bio ?? p.bio
          ..greeting = greeting ?? p.greeting
          ..examples = examples ?? p.examples
          ..emoji = emoji ?? p.emoji
          ..avatarPath = avatarPath ?? p.avatarPath
          ..color = color ?? p.color
          ..modelProvider = modelProvider ?? p.modelProvider
          ..modelId = modelId ?? p.modelId
          ..modelFallback = modelFallback ?? p.modelFallback
          ..modelReasoning = identical(modelReasoning, _keep) ? p.modelReasoning : modelReasoning as ReasoningEffort?
          ..thinking = identical(thinking, _keep) ? p.thinking : thinking as bool?
          ..processDetails = identical(processDetails, _keep) ? p.processDetails : processDetails as bool?
          ..showToolCalls = identical(showToolCalls, _keep) ? p.showToolCalls : showToolCalls as bool?
          ..proactiveFreq = proactiveFreq ?? p.proactiveFreq
          ..worldBookIds = worldBookIds ?? p.worldBookIds;
        if (clearSkillIds)
          p.skillIds = null;
        else if (skillIds != null) p.skillIds = skillIds;
      });

  void setPersonaSkills(Chat c, List<String>? ids) => _chat.updatePersona(c, (p) => p.skillIds = ids == null ? null : List<String>.from(ids));

  void setPersonaGen(Chat c, {required bool imageEnabled, required String imageProvider, required String imageModel, required String imageSize, required bool ttsEnabled, required TtsEngine? ttsEngine, required String ttsBaseUrl, required String ttsModel, required String ttsVoice, required bool ttsAutoSpeak}) => _chat.updatePersona(
      c,
      (p) => p
        ..imageEnabled = imageEnabled
        ..imageProvider = imageProvider
        ..imageModel = imageModel
        ..imageSize = imageSize
        ..ttsEnabled = ttsEnabled
        ..ttsEngine = ttsEngine
        ..ttsBaseUrl = ttsBaseUrl
        ..ttsModel = ttsModel
        ..ttsVoice = ttsVoice
        ..ttsAutoSpeak = ttsAutoSpeak);

  void deleteChat(Chat c) => _chat.deleteChat(c);
  void clearHistory(Chat c) => _chat.clearHistory(c);
  void deleteMsg(Chat c, Msg m) => _chat.deleteMsg(c, m);
  void editMsg(Chat c, Msg m, String text) => _chat.editMsg(c, m, text);
  void pinMsg(Chat c, Msg m, [bool? on]) => _chat.pinMsg(c, m, on);
  void acceptTransfer(Chat c, Msg m, {bool accept = true}) => _chat.acceptTransfer(c, m, accept: accept);
  void canvasRenderFailed(Chat c, Msg m, String error) => _chat.canvasRenderFailed(c, m, error);
  void togglePin(Chat c) => _chat.togglePin(c);
  void toggleMute(Chat c) => _chat.toggleMute(c);
  void clearAll() => _chat.clearAll();
  Msg addOut(Chat c, {String text = '', MsgKind kind = MsgKind.text, Map<String, dynamic>? data, String? reply}) => _chat.addOut(c, text: text, kind: kind, data: data, reply: reply);
  void send(Chat c, String text, {String? reply, MsgKind kind = MsgKind.text, Map<String, dynamic>? data}) => _chat.send(c, text, reply: reply, kind: kind, data: data);
  void sendBatch(Chat c, List<({MsgKind kind, Map<String, dynamic> data, String text})> items, {String? reply}) => _chat.sendBatch(c, items, reply: reply);
  void retry(Chat c, Msg m) => _chat.retry(c, m);
  void votePoll(Chat c, Msg m, int idx) => _chat.votePoll(c, m, idx);
  void setAskCustom(Chat c, Msg m, String text) => _chat.setAskCustom(c, m, text);
  bool submitAskPoll(Chat c, Msg m) => _chat.submitAskPoll(c, m);
  void skipAskPoll(Chat c, Msg m) => _chat.skipAskPoll(c, m);
  void regenerate(Chat c) => _chat.regenerate(c);
  bool busy(Chat c) => _chat.runner.busy(c);
  void stop(Chat c) => _chat.runner.stop(c);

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

  // ------------------------------------------------------------- trace/ask

  void traceThinking(Chat c, String delta) => _traces.traceThinking(c, delta);
  void endThinking(Chat c) => _traces.endThinking(c);
  Msg traceTool(Chat c, ToolCallPart call, {String mcp = ''}) => _traces.traceTool(c, call, mcp: mcp);
  void endTool(Chat c, Msg row, {required String result, required bool isError}) => _traces.endTool(c, row, result: result, isError: isError);
  void cancelAskForChat(String chatId) => _chat.cancelAskForChat(chatId);

  Future<String> askQuestionPoll(
    Chat chat,
    ConversationRun run,
    String question,
    List<String> options, {
    required bool multi,
    GenerationSend? send,
  }) async {
    final data = <String, dynamic>{
      'q': question,
      'opts': options,
      'votes': List<int>.filled(options.length, 0),
      'mine': <int>[],
      'multi': multi,
      'quiz': false,
      'anon': true,
      'ask': true,
      'closed': false,
    };
    Msg? message;
    if (send != null) {
      message = await send('', kind: MsgKind.poll, data: data);
      if (message == null) return 'Interrupted.';
    } else {
      message = Msg(
        id: _id(),
        out: false,
        text: '',
        time: _nowMs,
        kind: MsgKind.poll,
        data: data,
      );
      chat.msgs.add(message);
      chat.touch();
    }
    return _traces.waitForPoll(chat, message, run);
  }

  // -------------------------------------------------------------- human hooks

  bool get humanOn => humanMode.enabled;
  void humanInterrupt(Chat chat) => _chat.runner.interruptRun(chat);
  void humanOnUser(Chat chat) => humanMode.onUser(chat);
  String humanDescribe(Msg message) => humanMode.describeMessage(message);
  String humanDescribeFor(Chat chat, Msg message, {String? body}) => humanMode.describeMessage(message, hasAnyTools: humanHasAnyTool(chat), body: body);
  Msg humanSay(Chat chat, String text, {MsgKind kind = MsgKind.text, Map<String, dynamic>? data, String? reply, bool proactive = false}) => humanMode.say(chat, text, kind: kind, data: data, reply: reply, proactive: proactive);
  void humanEdit(Chat chat, Msg message, String text) => _chat.editMsg(chat, message, text);
  void humanPin(Chat chat, Msg message, [bool? on]) => _chat.pinMsg(chat, message, on);
  void humanAcceptTransfer(Chat chat, Msg message, {bool accept = true}) => _chat.acceptTransfer(chat, message, accept: accept);
  Future<bool> humanReply(Chat chat, {ScheduledTask? task}) => _chat.runner.replyTo(chat, trigger: task);
  Future<void> humanTick() => _proactive.tick();
  Future<void> triggerTaskNow(String id) => _proactive.triggerTaskNow(id);
  Future<void> runDueHeadless() => _proactive.runDueHeadless();

  String stickerMeaning(String id) {
    final sticker = human?.stickers.byId(id);
    if (sticker == null || sticker.kind == StickerKind.emoji) return '';
    final emotion = sticker.emotion.isEmpty ? '?' : sticker.emotion;
    return ' means $emotion${sticker.tags.isEmpty ? '' : ' (${sticker.tags.take(4).join('/')})'}';
  }

  // -------------------------------------------------------------- workspace

  Workspace? wsFor(Chat chat) => _conversationWorkspace.forChat(chat);
  bool wsActive(Chat chat) => _conversationWorkspace.active(chat);
  Future<WsContext?> wsContext(Chat chat, {Workspace? w}) => _conversationWorkspace.context(chat, w: w);
  Future<String?> wsPrompt(Chat chat) => _conversationWorkspace.prompt(chat);
  String wsSummary(Chat chat) => _conversationWorkspace.summary(chat);
  int wsLocalToolCount(Chat chat) => _conversationWorkspace.localToolCount(chat);
  bool wsAvailable(String name) => _conversationWorkspace.available(name);

  void closeWorkspaceSessions(String chatId) => unawaited(_conversationWorkspace.closeExecSessions(chatId));

  Future<List<HTool>> wsTools(Chat chat, [ConversationRun? run]) => _conversationWorkspace.tools(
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
  Future<Uint8List> wsReadBytes(Chat chat, String path) => _conversationWorkspace.readBytes(chat, path);

  void setSetting({String? base, String? key, String? mdl}) {
    final cfg = _ai;
    if (cfg == null) return;
    final provider = cfg.settings.providers.firstOrNull;
    if (provider == null) return;
    if (base != null) {
      final url = base.trim().isEmpty ? 'https://api.openai.com/v1' : base.trim();
      cfg.patchProvider(provider.id, (p) => p.copyWith(baseUrl: url));
    }
    if (key != null) cfg.saveApiKey(provider.id, key);
    if (mdl != null) {
      final id = mdl.trim().isEmpty ? 'gpt-4o-mini' : mdl.trim();
      for (final e in cfg.settings.pool.where((e) => e.providerId == provider.id).toList()) {
        cfg.removePoolEntry(e.id);
      }
      cfg.addPoolEntry(provider.id, id);
    }
    notifyListeners();
  }

  List<HTool> generationToolsFor(Chat chat, {required Future<Msg?> Function(String text, {MsgKind kind, Map<String, dynamic>? data}) send, AiCancel? cancel}) => generationTools(chat, cfg: _ai, voice: _speech, imageGen: _imageGen, send: send, cancel: cancel);

  bool canSeeImages(Chat chat) => _chat.context.capsFor(chat).vision;

  WorldContext worldContextFor(Chat c, {List<String>? recentMessages}) => _chat.context.worldContextFor(c, recentMessages: recentMessages);
  String genPromptFor(Chat c) => _ai == null || _speech == null ? '' : genCapabilityBlock(genPrefsFor(c, _ai!.settings, _speech!, imageGen: _imageGen));

  @visibleForTesting
  String worldSystemPromptFor(Chat c) => _chat.context.systemPrompt(c);
  @visibleForTesting
  Future<List<ChatTurn>> worldPreparedHistoryFor(Chat c) => _chat.context.preparedHistory(c, _chat.context.systemPrompt(c));
  List<Skill> skillsFor(Chat c) => _chat.context.skillsFor(c);
  String skillFragmentFor(Chat c) => _chat.context.skillFragmentFor(c);
  HTool? skillToolFor(Chat c) => _chat.context.skillToolFor(c);
  Future<DistillResult> distillMemory(Chat c, {int minNewMessages = 4, int minNewChars = 0, ModelRef? fallbackModel, AiCancel? cancel, bool force = false}) async {
    final hh = human, cfg = _ai;
    if (hh == null || cfg == null) return const DistillResult(ok: false);
    final res = await memoryDistiller.distill(chat: c, memory: hh.memory, aiConfig: cfg, compaction: compaction, fallbackModel: fallbackModel ?? _chat.context.leadModelFor(c), minNewMessages: minNewMessages, minNewChars: minNewChars, force: force, cancel: cancel);
    if (res.updated) hh.changed(memory: true);
    return res;
  }

  Future<DailyConsolidationReport> runDailyConsolidation({bool force = false, int? nowMs}) => _daily.runIfDue(force: force, nowMsOverride: nowMs);
  Future<CompactionReport> compactForTest(Chat chat) => _chat.context.compactForTest(chat);

  // ---------------------------------------------------------------- backups

  void markBackupDirty() => _backup.markDirty();
  AutoBackup get autoBackup => _backup.autoBackup;
  set autoBackup(AutoBackup policy) => _backup.autoBackup = policy;
  Future<void> setAutoBackup({String? mode, int? intervalMin, int? windowStart, int? windowEnd}) => _backup.setAutoBackup(mode: mode, intervalMin: intervalMin, windowStart: windowStart, windowEnd: windowEnd);
  Future<void> backupNow() => _backup.backupNow();
  @visibleForTesting
  Future<void> debugAutoBackupTick(DateTime now) => _backup.debugAutoBackupTick(now);
  Future<Uint8List?> readAutoBackup() => _backup.readAutoBackup();
  Future<bool> hasAutoBackupFile() => _backup.hasAutoBackupFile();
  @visibleForTesting
  set debugBackupSink(BackupSink? sink) => _backup.debugBackupSink = sink;
  @visibleForTesting
  set debugBackupDocsDir(Directory? dir) => _backup.debugBackupDocsDir = dir;
  @visibleForTesting
  Directory? get debugBackupDocsDir => _backup.debugBackupDocsDir;
  Future<Uint8List> exportBackupArchive({bool includeSecrets = false}) => _backup.exportBackupArchive(includeSecrets: includeSecrets);
  Future<BackupReport> importBackupArchive(List<int> bytes, {required bool overwrite}) => _backup.importBackupArchive(bytes, overwrite: overwrite);
  RemoteConfig get remoteBackup => _backup.remoteBackup;
  set remoteBackup(RemoteConfig config) => _backup.remoteBackup = config;
  Future<void> setRemoteBackup(RemoteConfig config) => _backup.setRemoteBackup(config);
  Future<RemoteResult> testRemoteBackup() => _backup.testRemoteBackup();
  Future<void> backupToRemoteNow() => _backup.backupToRemoteNow();
  Future<List<RemoteEntry>> listRemoteBackups() => _backup.listRemoteBackups();
  Future<BackupReport> restoreFromRemote(String name, {required bool overwrite}) => _backup.restoreFromRemote(name, overwrite: overwrite);

  void bump({bool dataChanged = true}) {
    if (dataChanged) markBackupDirty();
    notifyListeners();
  }
}

class StoreScope extends InheritedNotifier<Store> {
  const StoreScope({super.key, required Store store, required super.child}) : super(notifier: store);
}

extension StoreX on BuildContext {
  Store get store => Store.of(this);
}

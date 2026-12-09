import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/perf.dart';
import '../core/theme.dart';
import '../l10n/x.dart';
import 'agent/agent_mode.dart';
import 'ai/compaction.dart';
import 'ai/content.dart';
import 'ai/conversation_compaction.dart';
import 'ai/conversation_model.dart';
import 'ai/errors.dart';
import 'ai/prompt.dart';
import 'ai/provider_model.dart';
import 'ai/adapter.dart';
import 'ai_config.dart';
import 'backup/backup_module.dart';
import 'conversation/conversation_history.dart';
import 'conversation/plain_reply.dart';
import 'conversation/reply_run.dart';
import 'conversation/reply_tool.dart';
import 'conversation/reply_tool_executor.dart';
import 'db.dart';
import 'gen_prefs.dart';
import 'speech_config.dart';
import 'human/companion_conversation.dart';
import 'human/generation_tools.dart';
import 'human/hub.dart';
import 'human/notifications.dart';
import 'human/scheduler.dart';
import 'human/sticker_lib.dart';
import 'models.dart';
import 'skills/skill.dart';
import 'skills/skill_prompt.dart';
import 'skills/skill_store.dart';
import 'world_book/injector.dart';
import 'world_book/migrate.dart';
import 'world_book/world_book.dart';
import 'world_book/world_store.dart';
import 'workspace/conversation_workspace.dart';
import 'workspace/workspace.dart';
import 'workspace/workspace_bootstrap.dart';
import 'workspace/workspace_store.dart';
import 'workspace/workspace_tools.dart';

export 'conversation/reply_tool.dart' show HTool;
export 'human/companion_conversation.dart' show cleanBubble, looksLikeTikz, shortId;


// single source of truth for chats and settings
class Store extends ChangeNotifier {
  Store._(this._sp);
  final SharedPreferences _sp;
  final List<Chat> chats = [];
  final Map<String, ConversationRun> _runs = {};

  /// Pending ask polls by message id. An `ask` tool call registers its
  /// completer here and blocks; voting on the poll completes it, and a
  /// stop / interrupt / regenerate cancels it. Keyed by message id so a
  /// reloaded chat cannot complete the wrong wait.
  final Map<String, Completer<String>> _askPending = {};

  /// Message history storage. Null when SQLite is unavailable, which is the
  /// test harness and any platform the plugin does not reach; the blob in
  /// SharedPreferences carries the chats instead, exactly as before.
  ChatDb? _db;

  /// Ids of chats changed since the last flush. The listener marks; the flush
  /// writes one chat per id, so a keystroke in one draft no longer rewrites
  /// every conversation in the app. Ids rather than chat objects because a
  /// backup restore can swap the object under a live id.
  final Set<String> _dirtyIds = {};

  /// Message indexes changed inside a chat since the last flush, keyed by chat
  /// id. This is the incremental half of [_dirtyIds]: the id says *which* chat
  /// to write, this says *which rows* of it. Without it every flush rewrites
  /// the chat's whole history, so a streamed chunk in a 2000 message chat costs
  /// 2000 encodes and 2000 row writes. Empty for a chat means "the head changed
  /// but the messages did not" (a draft keystroke, a mute toggle), which still
  /// needs the head row written.
  final Map<String, Set<int>> _dirtyMsgs = {};

  /// A message id that changed without a usable index. Falling back to a full
  /// rewrite for that chat is always correct, just slower, so a message that
  /// cannot be located never silently fails to persist.
  final Set<String> _dirtyIdsFallback = {};

  /// Per-message streaming fan-out. A streamed chunk bumps one message's
  /// revision instead of notifying the whole store, so only the bubble that
  /// listens to that message repaints.
  final StreamBus streams = StreamBus();

  /// Per chat listener closures. Tearoffs cannot carry the chat, and a fresh
  /// `() => _onChat(c)` at remove time would not match the one at add time,
  /// so the closure is kept where removal can find it.
  final Map<Chat, VoidCallback> _chatListeners = {};

  /// How many of a chat's messages currently carry a change hook.
  ///
  /// Messages are appended from a dozen places — the send path, the trace rows,
  /// the greeting seeder, the humanize layer, the agent loop — and hooking each
  /// site by hand means the one that gets missed silently stops persisting.
  /// Comparing this count against `c.msgs.length` on the chat-level change
  /// signal catches every one of them for the price of an int compare, and only
  /// a real change pays for the re-walk.
  final Map<Chat, int> _hooked = {};

  /// Sidebar position per chat id, database ordinals when SQLite is on and
  /// list indexes when it is not. New chats take [maxOrd] + 1, so adding one
  /// cannot shuffle the existing ones.
  final Map<String, int> _chatOrd = {};

  int get maxOrd => _chatOrd.values.fold(-1, (a, b) => a > b ? a : b);

  /// humanize layer: settings, memory, stickers, scheduler, wallet, MCP
  HumanHub? human;

  /// workspace list and the feature switch. Its own notifier so the file
  /// browser does not rebuild the chat list on every rename.
  late final WorkspaceStore workspace;

  late final _conversationWorkspace = ConversationWorkspace(
    workspace: workspace,
    getStack: () => workspaceStack,
    isCancelled: (chat) => _runs[chat.id]?.cancelled ?? false,
    confirmWrite: (chat, write) async => wsReviewHandler == null ? true : wsReviewHandler!(write, chat),
    scheduleSave: _scheduleSave,
  );

  Workspace? wsFor(Chat chat) => _conversationWorkspace.forChat(chat);
  bool wsActive(Chat chat) => _conversationWorkspace.active(chat);
  Future<WsContext?> wsContext(Chat chat, {Workspace? w}) => _conversationWorkspace.context(chat, w: w);
  Future<String?> wsPrompt(Chat chat) => _conversationWorkspace.prompt(chat);
  String wsSummary(Chat chat) => _conversationWorkspace.summary(chat);
  int wsLocalToolCount(Chat chat) => _conversationWorkspace.localToolCount(chat);
  bool wsAvailable(String name) => _conversationWorkspace.available(name);

  Future<List<HTool>> wsTools(Chat chat, [ConversationRun? run]) => _conversationWorkspace.tools(
    chat,
    onMeta: run == null ? null : (meta) {
      final row = run.toolRow;
      if (row == null) return;
      row.data['ws'] = meta.toJson();
      chat.touch();
      _scheduleSave();
    },
  );

  /// Installed skills and the per role selection. Its own notifier so the
  /// skills page does not rebuild the chat list on every toggle.
  late final SkillStore skills;

  /// World books and the per persona bindings. The binding itself rides on
  /// the persona (`Persona.worldBookIds`) so it serialises with the chat,
  /// while the books live here, shared across every role that names them.
  late final WorldStore worldBooks;

  /// The environment stack. Set at startup by main so the tool layer and the
  /// environment page share one channel and one installer.
  WorkspaceStack? workspaceStack;

  /// Asked before a workspace write lands, with the diff already computed. Set
  /// by main.dart next to askHandler. Null means a headless reply, which writes
  /// without asking because there is nobody there to ask.
  ///
  /// The chat is passed in because "allow this for the rest of the conversation"
  /// writes to its binding, and the tool handler has no argument for it.
  Future<bool?> Function(WsPendingWrite write, Chat chat)? wsReviewHandler;

  Timer? _humanTimer;
  Timer? _saveTimer;

  late final _backup = BackupCoordinator(_StoreBackupHost(this));
  BackupCoordinator get _backups => _backup;

  /// False when the chat list could not be read in full: the database failed
  /// to open or answer, a record was skipped, or a legacy blob had to stand in
  /// for a database that may already hold newer rows. The UI still receives
  /// every readable chat; the automatic writers refuse to replace the last
  /// archive from a state like that, so a bad launch cannot destroy the copy
  /// that was written while the data was whole.
  bool _loadReliable = true;
  bool get loadReliable => _loadReliable;
  int _seq = 0;

  /// Provider list, fallback chain and API keys. Set once at startup.
  AiConfig? _ai;

  /// The voice module. Held separately from the AI config because it is a
  /// module of its own, not a provider in the chat list.
  SpeechConfig? _speech;

  /// The last node that actually answered, shown as a footer on the reply.
  String? lastServedBy;
  AiConfig get aiConfig => _ai!;

  /// The voice module. Attached during [load] rather than from main, so a
  /// widget test that only builds a [Store] still has one: the drawing and
  /// speech tools read this, and a missing module silently drops both.
  SpeechConfig get speechConfig => _speech!;

  AiConfig? get aiOrNull => _ai;
  SpeechConfig? get speechOrNull => _speech;
  SharedPreferences get prefs => _sp;

  /// The nodes a chat actually runs on. A persona model override goes in front
  /// of the global chain, or stands alone when the persona opted out of the
  /// fallback, so one bad model cannot quietly reroute an override.
  List<ChainNode> chainFor(Chat chat) {
    final config = _ai;
    if (config == null) return const [];
    return conversationChain(
      config.settings.chain,
      conversationId: chat.id,
      providerId: chat.persona.modelProvider,
      modelId: chat.persona.modelId,
      allowFallback: chat.persona.modelFallback,
    );
  }

  ConversationModel? _modelFor(Chat chat, {bool trackServing = true}) {
    final config = _ai;
    return config == null ? null : GatewayConversationModel(
      gateway: config.gateway,
      nodes: () => chainFor(chat),
      sessionId: chat.id,
      onServing: trackServing ? (model) => lastServedBy = model : null,
    );
  }

  List<HTool> _generationTools(
    Chat chat, {
    required Future<Msg?> Function(String text, {MsgKind kind, Map<String, dynamic>? data}) send,
    AiCancel? cancel,
  }) => generationTools(chat, cfg: _ai, voice: _speech, send: send, cancel: cancel);

  late final _companion = CompanionConversation(
    hub: () => human,
    chats: () => chats,
    latestChat: () => sorted.firstOrNull,
    activeRuns: _runs,
    nextId: _id,
    openChatId: () => openId,
    hapticsEnabled: () => haptics,
    advance: _advance,
    save: _save,
    service: _service,
    describe: _describe,
    systemPrompt: _systemPrompt,
    history: _history,
    preparedHistory: _preparedHistory,
    compact: _compact,
    modelFor: _modelFor,
    thinkingFor: thinkingFor,
    maxPasses: () => agentMaxPass,
    canSeeImages: (chat) {
      final config = _ai;
      return config != null && chainCaps(config.settings, chainFor(chat)).vision;
    },
    traceThinking: traceThinking,
    endThinking: endThinking,
    workspaceTools: wsTools,
    workspacePrompt: wsPrompt,
    closeWorkspaceSessions: (chatId) {
      unawaited(_conversationWorkspace.closeExecSessions(chatId));
    },
    skillToolFor: skillToolFor,
    genTools: _generationTools,
    executeTool: _executeTool,
    waitForPoll: _waitForPoll,
    cancelAskForChat: cancelAskForChat,
    worldBooks: worldBooks,
  );

  bool get humanOn => _companion.humanOn;
  void humanInterrupt(Chat chat) => _companion.humanInterrupt(chat);
  void humanOnUser(Chat chat, String text) => _companion.humanOnUser(chat, text);
  String humanDescribe(Msg message) => _companion.humanDescribe(message);
  Msg humanSay(Chat chat, String text, {MsgKind kind = MsgKind.text, Map<String, dynamic>? data, String? reply, bool proactive = false}) =>
      _companion.humanSay(chat, text, kind: kind, data: data, reply: reply, proactive: proactive);
  void humanEdit(Chat chat, Msg message, String text) => _companion.humanEdit(chat, message, text);
  void humanPin(Chat chat, Msg message, [bool? on]) => _companion.humanPin(chat, message, on);
  void humanAcceptTransfer(Chat chat, Msg message, {bool accept = true}) =>
      _companion.humanAcceptTransfer(chat, message, accept: accept);
  Future<bool> humanReply(Chat chat, {ScheduledTask? task}) => _companion.humanReply(chat, task: task);
  Future<void> humanTick() => _companion.humanTick();
  Future<void> triggerTaskNow(String id) => _companion.triggerTaskNow(id);
  Future<void> runDueHeadless() => _companion.runDueHeadless();
  Future<void> runClingyHeadless() => _companion.runClingyHeadless();

  int get _nowMs => DateTime.now().millisecondsSinceEpoch;

  /// My own persona cards, the SillyTavern persona side of the app
  final List<UserPersona> personas = [];
  String _activePersonaId = '';
  String? _defaultPersonaId;
  /// ai persona name -> ids of my cards locked to it
  final Map<String, List<String>> charLocks = {};

  /// stands in while the store has no cards at all, so the ui never has to
  /// null check the card it is editing
  final UserPersona _placeholder = UserPersona(id: '', name: 'You');

  /// The bio stays a short blurb shown on the profile, it is never injected.
  /// The long form of "who I am" lives in the persona cards.
  String userBio = '';
  bool haptics = true;
  bool countMuted = false;
  bool dark = false;
  double textSize = 16;
  double bubbleRadius = 17;

  /// Global chat wallpaper. Empty draws the plain procedural gradient, the
  /// default. A conversation can override this in either direction.
  String wallpaperPath = '';

  /// Whether that wallpaper is blurred. Photos behind text are hard to read,
  /// so this defaults on.
  bool wallpaperBlur = true;

  /// Accent lifted out of the wallpaper, ARGB, or null to keep the stock one.
  int? wallpaperColor;

  /// Which outgoing bubble gradient to draw when [wallpaperColor] is set, as an
  /// index into [BubbleGrad.values]. Stored as an int rather than a name so an
  /// older build reading a newer value cannot fall over on an unknown string.
  int wallpaperBubbleGrad = BubbleGrad.medium.index;

  String? openId;
  List<String> recentEmoji = [];
  List<String> recentSearch = [];

  // ---- the two reply switches, global half of a setting the persona can take

  /// Show what the model thinks before it answers. Off by default so a plain
  /// assistant still reads like a chat and not like a console.
  bool showThinking = false;

  /// Let the model call tools (MCP and the local ones) and show every step of
  /// it. Independent of the humanize layer: on a plain chat this hands the
  /// model the MCP catalogue, under humanize it adds the step display to the
  /// tools that layer already offers.
  bool agentMode = false;

  /// How many tool passes one reply may run before the store pulls the brake.
  /// 0 runs without a cap: the loop only spins while the model keeps asking
  /// for tools, so a well behaved model never lands on the brake anyway.
  /// Eight covers every sane agent task, which is why it is the default.
  int agentMaxPass = 8;

  /// False until the first-run wizard finishes. Every install starts false, so
  /// an upgrade lands in the wizard exactly once too; the last step is the
  /// only thing that flips it.
  bool onboarded = false;

  /// Persona override wins, the global switch is the fallback. A persona that
  /// never touched the row has null on both halves and simply follows.
  bool thinkingFor(Chat c) => c.persona.thinking ?? showThinking;
  bool agentFor(Chat c) => c.persona.agent ?? agentMode;

  /// null follows the device language, anything else is one of the tags the
  /// arb files are named after
  String? localeTag;

  /// Release tag the user asked not to be reminded of again. Empty means no
  /// version is skipped: a new tag always shows, a skipped one only on a
  /// manual check from settings.
  String skippedRelease = '';

  static Future<Store> load({String? dbPath}) async {
    final s = Store._(await SharedPreferences.getInstance());
    // base/key/model now live in AiConfig and are migrated there
    s._loadPersonas();
    s.human = await HumanHub.load(s._sp);
    s.workspace = await WorkspaceStore.load(s._sp);
    s.skills = await SkillStore.load(s._sp);
    s.worldBooks = await WorldStore.load(s._sp);
    s.userBio = s._sp.getString('userBio') ?? '';
    s.haptics = s._sp.getBool('haptics') ?? true;
    s.countMuted = s._sp.getBool('countMuted') ?? false;
    s.showThinking = s._sp.getBool('showThinking') ?? false;
    s.agentMode = s._sp.getBool('agentMode') ?? false;
    s.agentMaxPass = s._sp.getInt('agentMaxPass') ?? 8;
    s.onboarded = s._sp.getBool('onboarded') ?? false;
    s.dark = s._sp.getBool('dark') ?? false;
    s.textSize = s._sp.getDouble('textSize') ?? 16;
    s.bubbleRadius = s._sp.getDouble('radius') ?? 17;
    s.wallpaperPath = s._sp.getString('wallpaper') ?? '';
    s.wallpaperBlur = s._sp.getBool('wallpaperBlur') ?? true;
    final wc = s._sp.getInt('wallpaperColor');
    s.wallpaperColor = wc == null || wc == 0 ? null : wc;
    // clamped rather than trusted: a value written by a build with more levels
    // than this one would otherwise index off the end of BubbleGrad.values
    s.wallpaperBubbleGrad = (s._sp.getInt('wallpaperBubbleGrad') ?? BubbleGrad.medium.index).clamp(0, BubbleGrad.values.length - 1);
    s.recentEmoji = s._sp.getStringList('recentEmoji') ?? [];
    s.recentSearch = s._sp.getStringList('recentSearch') ?? s._sp.getStringList('recentSearches') ?? [];
    final lang = s._sp.getString('locale');
    s.localeTag = lang == null || lang.isEmpty ? null : lang;
    s.skippedRelease = s._sp.getString('skippedRelease') ?? '';
    await s._loadChats(dbPath: dbPath);
    s._backups.load();
    s._backup.watchHumanForBackup();
    // the voice module rides along here rather than being handed in from main:
    // it reads the same SharedPreferences this store already holds, and every
    // path that builds a Store gets a working module without a second load.
    s.attachSpeech(SpeechConfig.fromPrefs(s._sp));
    themeCtl.setDark(s.dark, animate: false);
    return s;
  }

  /// The chat list, from SQLite when there is a database and from the
  /// SharedPreferences blob when there is not.
  ///
  /// Upgrading is automatic and safe to interrupt: a legacy blob is moved into
  /// the database in one transaction, and the blob key is removed only after
  /// every record that went in was readable and the migration committed. If
  /// anything disagrees, the blob stays and remains the source of truth for a
  /// later attempt.
  Future<void> _loadChats({String? dbPath}) async {
    final raw = _sp.getString('chats');
    var reliable = true;
    try {
      _db = await ChatDb.open(path: dbPath);
    } catch (_) {
      _db = null;
      reliable = false;
    }

    if (_db != null) {
      if (!await _migrateBlob(raw)) reliable = false;
      try {
        chats.addAll(await _db!.loadChats(onSkipped: (_) => reliable = false));
        try {
          _chatOrd.addAll(await _db!.chatOrds());
        } catch (_) {
          // Positions are cosmetic; the chats themselves are still readable.
          reliable = false;
        }
        for (var i = 0; i < chats.length; i++) {
          _chatOrd.putIfAbsent(chats[i].id, () => i);
        }
        // Read one history at a time. An error on one chat keeps every chat
        // already loaded, and a head with only part of its rows is still more
        // than the all-or-nothing fallback used to keep.
        for (final c in chats) {
          try {
            c.msgs.addAll(await _db!.loadMsgs(c.id, onSkipped: (_) => reliable = false));
          } catch (_) {
            reliable = false;
          }
        }
      } catch (_) {
        // a database that opened but cannot be read falls back to the blob.
        // The fallback is not proof the load is complete, so the auto backup
        // guard stays closed.
        _db = null;
        chats.clear();
        _chatOrd.clear();
        reliable = false;
      }
    }

    // no database, or one that could not be read: the blob path, exactly as
    // every build before this one. Each record is read on its own so one bad
    // chat no longer costs the rest.
    if (_db == null) {
      if (raw != null) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! List) {
            reliable = false;
          } else {
            for (final j in decoded) {
              if (j is! Map) {
                reliable = false;
                continue;
              }
              try {
                chats.add(Chat.fromJson(j.cast<String, dynamic>()));
              } catch (_) {
                reliable = false;
              }
            }
          }
        } catch (_) {
          chats.clear();
          reliable = false;
        }
      }
    }

    _loadReliable = reliable;

    for (var i = 0; i < chats.length; i++) {
      _chatOrd.putIfAbsent(chats[i].id, () => i);
    }
    for (final c in chats) {
      _listen(c);
    }
    // the character cards of an older build become world books, bound to the
    // very role they belonged to; runs after the chats are in memory and
    // before anything is saved, so a migrated card sheds its legacy block on
    // the first write that follows
    await _migrateCharacterCards();
  }

  /// The pre-world-book character card, moved into a book per role.
  ///
  /// A card that is empty or unreadable produces no book at all: an upgrade
  /// must not litter the world book page with a placeholder per chat. A card
  /// with something in it becomes one book named after the role, whose
  /// entries are all constant, because the card was always injected and a
  /// keyword-gated entry would quietly change how the role plays.
  Future<void> _migrateCharacterCards() async {
    var moved = 0;
    for (final c in chats) {
      final raw = c.human.legacyCard;
      if (raw == null || LegacyCardSheet.isEmpty(raw)) continue;
      try {
        final entries = LegacyCardSheet.entries(raw, newEntryId: worldBooks.newEntryId);
        if (entries.isEmpty) continue;
        final name = c.persona.name.trim().isEmpty ? 'Character card' : c.persona.name.trim();
        final book = await worldBooks.create(name: name, entries: entries);
        final bound = [...? c.persona.worldBookIds, book.id];
        c.persona.worldBookIds = bound;
      } catch (_) {
        // a card that cannot be moved stays where it is; nothing is lost and
        // the legacy block still sits in the chat json for a later attempt
        continue;
      }
      c.human.legacyCard = null;
      moved++;
    }
    if (moved > 0) {
      // the card lives in the chat json, so the drop of the legacy block is
      // itself a change worth writing
      for (final c in chats) {
        if (c.persona.worldBookIds != null) _onChat(c);
      }
      notifyListeners();
    }
  }

  /// Moves the legacy chat blob into SQLite. Only runs while the blob key is
  /// still present, so this is once per install. Returns true only when every
  /// record was readable, the migration committed, and the key was dropped.
  /// A false result keeps the blob and marks the load unreliable, so a
  /// partially readable history can never replace the last good archive.
  Future<bool> _migrateBlob(String? raw) async {
    if (raw is! String) return true;
    List decoded;
    try {
      decoded = jsonDecode(raw) as List;
    } catch (_) {
      return false; // an unreadable blob cannot be verified, leave it alone
    }
    var valid = 0;
    var readable = true;
    final ids = <String>{};
    for (final entry in decoded) {
      if (entry is! Map) {
        readable = false;
        continue;
      }
      final id = entry['id'];
      if (id is! String || id.isEmpty || !ids.add(id)) {
        readable = false;
        continue;
      }
      valid++;
      try {
        // Match the loader's tolerance: a chat without messages is still a
        // chat, but a record the chat parser cannot rebuild stays in the blob.
        final map = Map<String, dynamic>.from(entry);
        map['msgs'] ??= <dynamic>[];
        Chat.fromJson(map);
      } catch (_) {
        readable = false;
      }
    }
    var migrated = 0;
    try {
      migrated = await _db!.migrateFrom(raw);
    } catch (_) {
      return false; // the blob stays, next run tries again
    }
    if (!readable || migrated != valid) return false; // keep the blob
    if (!await _sp.remove('chats')) return false;
    return true;
  }

  static Store of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<StoreScope>()!.notifier!;
  static Store read(BuildContext c) => (c.getElementForInheritedWidgetOfExactType<StoreScope>()!.widget as StoreScope).notifier!;

  /// Called once from [load], right after the module has read its keys.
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

  /// Foreground heartbeat of the scheduler, wired to notifications once. The
  /// background isolate does not call this, it runs [runDueHeadless] instead.
  void startHuman() {
    final hh = human;
    if (hh == null || _humanTimer != null) return;
    hh.onNotify = (chatId, msgId, title, body) => unawaited(Notifier.instance.show(msgId, title, body));
    hh.onCancelNotify = (msgId) => unawaited(Notifier.instance.cancel(msgId));
    unawaited(hh.mcp.refresh(hh.mcpServers).then((_) => hh.changed()));
    _humanTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      humanTick();
      // the auto backup shares the scheduler heartbeat: no second timer, and
      // the tick itself decides per mode whether anything is due
      unawaited(_backups.tick());
    });
    unawaited(humanTick());
  }

  /// Stops every live wire of this instance so the process can restart on
  /// restored files. Only the full zip restore calls this: the widget tree is
  /// about to be rebuilt on a fresh [Store.load], and a stray heartbeat or a
  /// half flushed save from the old instance would write into files that no
  /// longer belong to it.
  Future<void> shutdownForReplace() async {
    _humanTimer?.cancel();
    _humanTimer = null;
    _saveTimer?.cancel();
    _saveTimer = null;
    await _backups.waitForWrites();
    for (final c in chats) {
      _unlisten(c);
    }
    try {
      await _db?.close();
    } catch (_) {}
    _db = null;
  }

  String _id() => '${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  // dialogs order pinned first then newest
  List<Chat> get sorted {
    final l = [...chats];
    l.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.lastTime.compareTo(a.lastTime);
    });
    return l;
  }

  int unreadOf(Chat c) => c.unread > 0 ? c.unread : (c.markedUnread ? 1 : 0);

  int get totalUnread => chats.where((c) => countMuted || !c.muted).fold(0, (a, c) => a + c.unread);

  // bytes held by attachments in every chat
  int get attachBytes {
    var n = 0;
    for (final c in chats) {
      for (final m in c.msgs) {
        n += (m.data['size'] as num?)?.toInt() ?? 0;
      }
    }
    return n;
  }

  // drop the local media refs but keep the messages
  void clearMedia() {
    for (final c in chats) {
      c.msgs.removeWhere((m) => m.kind == MsgKind.photo || m.kind == MsgKind.video || m.kind == MsgKind.file || m.kind == MsgKind.music);
      c.touch();
    }
  }

  // every hit of a query across chats newest first
  List<(Chat, Msg)> searchAll(String q, {Chat? only, bool Function(Msg)? where}) {
    final t = q.trim().toLowerCase();
    final out = <(Chat, Msg)>[];
    for (final c in only == null ? chats : [only]) {
      for (final m in c.msgs) {
        if (m.service) continue;
        if (where != null && !where(m)) continue;
        if (t.isEmpty || m.haystack.contains(t)) out.add((c, m));
      }
    }
    out.sort((a, b) => b.$2.time.compareTo(a.$2.time));
    return out;
  }

  void _onChat(Chat c) {
    _dirtyIds.add(c.id);
    // A chat that grew a message since the last walk has an unhooked one, so
    // re-walk before the flush reads the hooks. This is what makes the
    // incremental path safe to rely on rather than something every one of the
    // dozen append sites has to remember to feed.
    if ((_hooked[c] ?? -1) != c.msgs.length) {
      // The transcript shape moved: rows were appended or removed, which the
      // per-message dirty set cannot express (a new row is not a change to an
      // old one, and a removed row leaves no index behind). A full rewrite is
      // the only correct statement of that, and it is rare enough - one per
      // message, not one per chunk - to stay cheap.
      _dirtyIdsFallback.add(c.id);
      _reindex(c);
    }
    notifyListeners();
    _scheduleSave();
  }

  /// Marks one message of [c] as changed.
  ///
  /// Wired to [Msg.onChange], which every message owns but nothing had ever
  /// pointed at a listener: the store learned a chat was dirty through
  /// `Chat.touch()` alone, which says nothing about *which* message moved and
  /// so forced every flush to rewrite the whole history. [i] is the index the
  /// hook was built with; it is validated here rather than trusted, so a message
  /// that has moved, been deleted or been detached from the transcript falls
  /// back to the whole-chat path instead of writing the wrong row.
  void _onMsg(Chat c, Msg m, int i) {
    _dirtyIds.add(c.id);
    if (i < 0 || i >= c.msgs.length || !identical(c.msgs[i], m)) {
      // The index the hook was built with no longer names this message: the
      // list was reordered, spliced or restored under it. Falling back to the
      // whole-chat rewrite is always correct, just slower.
      _dirtyIdsFallback.add(c.id);
    } else {
      (_dirtyMsgs[c.id] ??= <int>{}).add(i);
      // The bubble's own pixels moved. Bumping its revision repaints that
      // bubble alone; the page is not notified, which is the whole point.
      streams.bump(m.id);
    }
    _scheduleSave();
  }

  /// Wires [c] so edits to it reach storage, the way every chat loaded at
  /// startup is wired.
  void _listen(Chat c) {
    if (_chatListeners.containsKey(c)) return;
    final fn = () => _onChat(c);
    _chatListeners[c] = fn;
    c.addListener(fn);
    // Each message reports its own changes. This is the hook that makes the
    // incremental flush possible; without it the only signal is the chat-level
    // one, which cannot name a row.
    _reindex(c);
  }

  void _unlisten(Chat c) {
    final fn = _chatListeners.remove(c);
    if (fn != null) c.removeListener(fn);
    for (final m in c.msgs) {
      m.onChange = null;
    }
    _dirtyMsgs.remove(c.id);
    _dirtyIdsFallback.remove(c.id);
    _hooked.remove(c);
  }

  /// Attaches the per-message change hook to a message that was just added.
  ///
  /// A message constructed after [_listen] ran has no `onChange` yet, and the
  /// streaming path constructs the live bubble mid-run, so every append goes
  /// through here. The owning chat and the index are passed rather than looked
  /// up: the caller knows both, and a scan of the history per chunk would cost
  /// more than the incremental save it exists to make cheap. The index is
  /// validated against the list at call time, so a stale one degrades to the
  /// full rewrite rather than writing the wrong row.
  void _watch(Msg m, Chat c, [int? at]) {
    final i = at ?? c.msgs.indexOf(m);
    m.onChange = (_) => _onMsg(c, m, i);
  }

  /// Re-points every message's hook at its current index.
  ///
  /// Called whenever the list is restructured (a load, a restore, a delete that
  /// shifts the tail) because the captured index would otherwise name a
  /// different message.
  void _reindex(Chat c) {
    for (var i = 0; i < c.msgs.length; i++) {
      _watch(c.msgs[i], c, i);
    }
    _hooked[c] = c.msgs.length;
  }

  /// Floor between two flushes while changes keep arriving.
  ///
  /// This is kelivo's `LatestWinsCheckpointWriter.minimumInterval`, 250 ms, and
  /// it exists because the previous implementation was a plain reset debounce:
  /// every change cancelled the timer and started a fresh 400 ms one, so a
  /// stream that produced a delta more often than that never flushed at all
  /// until the reply ended. A ten minute answer, or a phone that kills the app
  /// mid-reply, lost the whole thing. Here a pending flush is never pushed back,
  /// so the transcript is written at least four times a second while it grows.
  static const _flushMinInterval = Duration(milliseconds: 250);

  /// How long to wait after the last change before writing, when nothing is
  /// arriving. Keeps a typing user from writing on every keystroke.
  static const _flushIdle = Duration(milliseconds: 400);

  DateTime? _lastSaveAt;

  /// Schedules the next flush.
  ///
  /// An already pending flush is left alone rather than postponed. That single
  /// difference is what turns the old starving reset-debounce into a
  /// bounded-staleness writer: the write happens no later than
  /// [_flushMinInterval] after the previous one, whatever the delta rate.
  void _scheduleSave() {
    _markBackupDirty();
    if (_saveTimer?.isActive ?? false) return;
    final last = _lastSaveAt;
    var wait = _flushIdle;
    if (last != null) {
      final since = DateTime.now().difference(last);
      if (since < _flushMinInterval) wait = _flushMinInterval - since;
    }
    _saveTimer = Timer(wait, _save);
  }

  /// Says the chat list itself changed, rather than the contents of one chat.
  ///
  /// Public because the backup restore is an extension and an extension cannot
  /// reach notifyListeners. The whole list is marked: a restore swaps or adds
  /// chats wholesale, and each of them must be written back.
  void chatsChanged() {
    _dirtyIds.addAll(chats.map((e) => e.id));
    // A restore replaces chat objects wholesale, so every message row of every
    // chat is new. Marking them head-only here would write the metadata and
    // silently keep the old bodies.
    _dirtyIdsFallback.addAll(chats.map((e) => e.id));
    bump();
    _scheduleSave();
  }

  void _markBackupDirty() => _backups.markDirty();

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


  /// Rebuilds listeners after a change. Backup bookkeeping does not change
  /// the exported data and should not schedule another backup.
  void bump({bool dataChanged = true}) {
    if (dataChanged) _markBackupDirty();
    notifyListeners();
  }

  /// Stops the periodic timers. The app never calls this (the process owns
  /// them); it exists so tests can shut a store down cleanly.
  @visibleForTesting
  void shutdown() {
    _humanTimer?.cancel();
    _humanTimer = null;
  }

  /// Persists what changed since the last flush: on SQLite the touched chats,
  /// one transaction each, otherwise the whole list as the single blob.
  ///
  /// A dirty id without a live chat is the deletion path: its database row
  /// has to go. The blob path cannot lose a deletion because it rewrites the
  /// surviving list in full.
  void _save() {
    _lastSaveAt = DateTime.now();
    final db = _db;
    if (db == null) {
      _sp.setString('chats', jsonEncode(chats.map((e) => e.toJson()).toList()));
      _dirtyIds.clear();
      _dirtyMsgs.clear();
      _dirtyIdsFallback.clear();
      return;
    }
    if (_dirtyIds.isEmpty) return;
    final ids = [..._dirtyIds];
    final dirty = Map<String, Set<int>>.from(_dirtyMsgs);
    final fallback = Set<String>.of(_dirtyIdsFallback);
    _dirtyIds.clear();
    _dirtyMsgs.clear();
    _dirtyIdsFallback.clear();
    unawaited(_saveChats(db, ids, dirty, fallback));
  }

  /// Serializes the actual writes.
  ///
  /// [_save] can fire again while a previous flush is still on the SQLite
  /// thread — a stream produces a chunk every few tens of milliseconds and the
  /// debounce only spaces the *starts* — so two flushes could otherwise
  /// interleave transactions against the same chat and one could read the other
  /// half applied. Chaining on this future keeps them in order without blocking
  /// the caller.
  Future<void> _writes = Future<void>.value();

  Future<void> _saveChats(ChatDb db, List<String> ids, Map<String, Set<int>> dirty, Set<String> fallback) async {
    _writes = _writes.then((_) => _saveChatsNow(db, ids, dirty, fallback));
    return _writes;
  }

  Future<void> _saveChatsNow(ChatDb db, List<String> ids, Map<String, Set<int>> dirty, Set<String> fallback) async {
    for (final id in ids) {
      final at = chats.indexWhere((e) => e.id == id);
      try {
        if (at < 0) {
          _chatOrd.remove(id);
          await db.deleteChat(id);
        } else {
          final c = chats[at];
          _chatOrd[id] ??= maxOrd + 1;
          // Three states, and they have to stay distinct:
          //   null        -> the messages changed wholesale (or moved under
          //                  their hooks), so rewrite the lot
          //   {}          -> only the head changed, so write no message rows
          //   {i, j, ...} -> rewrite just those, which is the streaming case
          final rows = fallback.contains(id) ? null : (dirty[id] ?? const <int>{});
          await db.saveChat(c, _chatOrd[id]!, msgs: c.msgs, dirty: rows);
        }
      } catch (_) {
        // a failed write must not take the run that touched the chat down
        // with it; the in memory copy is intact, the row keeps its old shape
      }
    }
  }

  /// Writes into the first provider and the first chain node, so the old
  /// single endpoint editor keeps working against the new chain model.
  void setSetting({String? base, String? key, String? mdl}) {
    final cfg = _ai;
    if (cfg == null) return;
    final provider = cfg.settings.providers.firstOrNull;
    if (provider == null) return;

    if (base != null) {
      cfg.patchProvider(provider.id, (p) => p.baseUrl = base.trim().isEmpty ? 'https://api.openai.com/v1' : base.trim());
    }
    if (key != null) {
      cfg.saveApiKey(provider.id, key);
    }
    if (mdl != null) {
      final id = mdl.trim().isEmpty ? 'gpt-4o-mini' : mdl.trim();
      ChainNode? node;
      for (final n in activeChain(cfg.settings)) {
        if (n.providerId == provider.id) {
          node = n;
          break;
        }
      }
      if (node != null) {
        cfg.removeChainNode(node.id);
      }
      cfg.addChainNode(provider.id, id);
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------- personas

  void _loadPersonas() {
    final raw = _sp.getString('userPersonas');
    if (raw != null) {
      try {
        for (final j in jsonDecode(raw) as List) {
          // per card, not per list: one malformed entry must never again wipe
          // every persona, which is the "my profile disappeared" update bug
          try {
            if (j is! Map) continue;
            final p = UserPersona.fromJson(j.cast<String, dynamic>());
            if (p.id.isNotEmpty) personas.add(p);
          } catch (_) {
            // skip the broken card, keep the rest
          }
        }
      } catch (_) {
        personas.clear();
      }
    }

    // older builds only had a name, a bio and a photo, so fold those into the
    // very first card rather than losing what the user already wrote
    if (personas.isEmpty) {
      final name = _sp.getString('userName') ?? _sp.getString('user');
      final avatar = _sp.getString('userAvatar') ?? '';
      if (name == null && avatar.isEmpty) return;
      final card = UserPersona(
        id: _pid(),
        name: (name == null || name.trim().isEmpty) ? 'You' : name.trim(),
        description: _sp.getString('userBio') ?? '',
        avatarPath: avatar,
        color: 4,
      );
      personas.add(card);
      _activePersonaId = card.id;
      _defaultPersonaId = card.id;
      _savePersonas();
      // the bio moved into the card, keep the display copy in step with it
      userBio = card.description;
    }

    _defaultPersonaId = _sp.getString('defaultPersona');
    final wanted = _sp.getString('activePersona');
    // a lock or a default left behind by a deleted card must not strand the app
    if (wanted != null && personas.any((p) => p.id == wanted)) {
      _activePersonaId = wanted;
    } else if (!personas.any((p) => p.id == _defaultPersonaId)) {
      _defaultPersonaId = null;
      _activePersonaId = personas.isEmpty ? '' : personas.first.id;
    } else {
      _activePersonaId = _defaultPersonaId!;
    }
    final locks = _sp.getString('personaCharLocks');
    if (locks != null) {
      try {
        for (final e in (jsonDecode(locks) as Map).entries) {
          final ids = (e.value as List).map((v) => v as String).where((id) => personas.any((p) => p.id == id)).toList();
          if (ids.isNotEmpty) charLocks[e.key as String] = ids;
        }
      } catch (_) {
        charLocks.clear();
      }
    }
  }

  void _savePersonas() {
    _markBackupDirty();
    _sp.setString('userPersonas', jsonEncode(personas.map((e) => e.toJson()).toList()));
    _sp.setString('activePersona', _activePersonaId);
    if (_defaultPersonaId != null) {
      _sp.setString('defaultPersona', _defaultPersonaId!);
    } else {
      _sp.remove('defaultPersona');
    }
    _sp.setString('personaCharLocks', jsonEncode(charLocks));
  }

  String _pid() => 'p${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  /// The card currently being edited. Never null, an empty store borrows a
  /// throwaway so the ui always has something to bind to.
  UserPersona get activePersona => _byId(_activePersonaId) ?? (personas.isEmpty ? _placeholder : personas.first);

  UserPersona? _byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final p in personas) {
      if (p.id == id) return p;
    }
    return null;
  }

  UserPersona? get defaultPersona => _byId(_defaultPersonaId);

  bool isDefault(String id) => _defaultPersonaId == id;

  /// Chat lock wins over character lock wins over the card in hand, the same
  /// order SillyTavern resolves loadPersonaForCurrentChat walks.
  UserPersona personaFor(Chat c) {
    final locked = _byId(c.personaId);
    if (locked != null) return locked;
    final byChar = _byId(_firstLockFor(c.persona.name));
    if (byChar != null) return byChar;
    final active = _byId(_activePersonaId);
    if (active != null) return active;
    return defaultPersona ?? (personas.isEmpty ? _placeholder : personas.first);
  }

  String? _firstLockFor(String charName) => charLocks[charName]?.firstWhere((id) => _byId(id) != null, orElse: () => '');

  UserPersona createPersonaCard({String name = '', String description = ''}) {
    final card = UserPersona(id: _pid(), name: name.trim(), description: description.trim(), color: personas.length % avatarColorCount);
    // a fresh card becomes the one in hand, that is what the user just touched
    personas.add(card);
    _activePersonaId = card.id;
    _savePersonas();
    notifyListeners();
    return card;
  }

  void updatePersonaCard(String id, void Function(UserPersona p) patch) {
    final card = _byId(id);
    if (card == null) return;
    patch(card);
    _savePersonas();
    notifyListeners();
  }

  /// Duplicates a card the way SillyTavern clones an avatar, description and
  /// position come along so it can be tweaked independently.
  UserPersona duplicatePersonaCard(String id) {
    final src = _byId(id);
    if (src == null) return activePersona;
    final copy = src.copyWith(name: '${src.name} copy');
    final card = UserPersona(id: _pid(), name: copy.name, title: copy.title, description: copy.description, avatarPath: copy.avatarPath, color: copy.color, position: copy.position, depth: copy.depth, role: copy.role);
    personas.add(card);
    _activePersonaId = card.id;
    _savePersonas();
    notifyListeners();
    return card;
  }

  void deletePersonaCard(String id) {
    personas.removeWhere((p) => p.id == id);
    for (final ids in charLocks.values) {
      ids.remove(id);
    }
    charLocks.removeWhere((_, ids) => ids.isEmpty);
    // a chat locked to the card that just went has to fall back too
    for (final c in chats) {
      if (c.personaId == id) {
        c.personaId = null;
        c.touch();
      }
    }
    if (_defaultPersonaId == id) _defaultPersonaId = null;
    if (_activePersonaId == id) _activePersonaId = personas.isEmpty ? '' : personas.first.id;
    _savePersonas();
    notifyListeners();
  }

  void selectPersona(String id) {
    if (_byId(id) == null) return;
    _activePersonaId = id;
    _savePersonas();
    notifyListeners();
  }

  void toggleDefaultPersona(String id) {
    if (_byId(id) == null) return;
    _defaultPersonaId = _defaultPersonaId == id ? null : id;
    _savePersonas();
    notifyListeners();
  }

  void toggleChatLock(Chat c, String id) {
    // a chat lock and a character lock are independent entries, SillyTavern
    // keeps both in one connections array, so unsetting one must leave the
    // other standing
    c.personaId = c.personaId == id ? null : id;
    saveChat(c);
  }

  void toggleCharLock(String charName, String id) {
    final ids = charLocks.putIfAbsent(charName, () => []);
    if (ids.contains(id)) {
      ids.remove(id);
    } else {
      ids.add(id);
    }
    if (ids.isEmpty) charLocks.remove(charName);
    _savePersonas();
    notifyListeners();
  }

  /// Cards locked to a given ai persona, used by the connections row
  List<UserPersona> lockedTo(String charName) {
    final out = <UserPersona>[];
    for (final id in charLocks[charName] ?? const <String>[]) {
      final p = _byId(id);
      if (p != null) out.add(p);
    }
    return out;
  }

  // --------------------------------------------------------------- identity

  /// Name and avatar follow the card in hand, so every screen that shows them
  /// picks up a switch without a single call site changing.
  String get userName => activePersona.name.trim().isEmpty ? 'You' : activePersona.name.trim();
  String get userAvatar => activePersona.avatarPath;

  void setProfile({String? name, String? bio}) {
    if (name != null) {
      final card = activePersona;
      card.name = name.trim().isEmpty ? 'You' : name.trim();
      _savePersonas();
    }
    if (bio != null) userBio = bio.trim();
    _sp.setString('userBio', userBio);
    bump();
  }

  // the photo lands on its own the moment it is picked, so it must not drag the
  // half edited name and bio along with it. Makes the card first: on a fresh
  // install there is none yet and writing onto the placeholder would look
  // saved until the next restart, then be gone.
  void setAvatar(String path) {
    final card = personas.isEmpty ? createPersonaCard() : activePersona;
    card.avatarPath = path;
    _savePersonas();
    notifyListeners();
  }

  void setHaptics(bool v) {
    haptics = v;
    _sp.setBool('haptics', v);
    bump();
  }

  void setCountMuted(bool v) {
    countMuted = v;
    _sp.setBool('countMuted', v);
    bump();
  }

  void setShowThinking(bool v) {
    showThinking = v;
    _sp.setBool('showThinking', v);
    bump();
  }

  void setAgentMode(bool v) {
    agentMode = v;
    _sp.setBool('agentMode', v);
    bump();
  }

  void setAgentMaxPass(int v) {
    agentMaxPass = v;
    _sp.setInt('agentMaxPass', v);
    bump();
  }

  /// Called by the last step of the onboarding. Flipping it rebuilds [TgApp]'s
  /// home, which is how the wizard hands over to the dialog list without any
  /// navigator surgery.
  void setOnboarded(bool v) {
    if (onboarded == v) return;
    onboarded = v;
    _sp.setBool('onboarded', v);
    notifyListeners();
  }

  void setDark(bool v) {
    dark = v;
    _sp.setBool('dark', v);
    themeCtl.setDark(v);
    bump();
  }

  void setTextSize(double v) {
    textSize = v;
    _sp.setDouble('textSize', v);
    bump();
  }

  void setRadius(double v) {
    bubbleRadius = v;
    _sp.setDouble('radius', v);
    bump();
  }

  void setWallpaper(String path) {
    final changed = wallpaperPath != path;
    wallpaperPath = path;
    if (path.isEmpty) {
      _sp.remove('wallpaper');
    } else {
      _sp.setString('wallpaper', path);
    }
    // The accent was read off whichever picture was set before, so it describes
    // an image that is no longer on screen. Left behind it would tint the whole
    // app from a wallpaper the user has just put away, and on a fresh pick it
    // would be a colour lifted from the old photo sitting under the new one.
    if (changed && wallpaperColor != null) {
      setWallpaperColor(null);
      return; // that already notified
    }
    bump();
  }

  void setWallpaperBlur(bool v) {
    wallpaperBlur = v;
    _sp.setBool('wallpaperBlur', v);
    bump();
  }

  /// Picks one of the three outgoing bubble gradients, as an index into
  /// [BubbleGrad.values].
  ///
  /// Only has a visible effect while [wallpaperColor] is set: that is the only
  /// case where the bubble is repainted at all, and with no seed the stock
  /// bubbles keep the treatment the palettes shipped with.
  void setWallpaperBubbleGrad(int index) {
    final v = index.clamp(0, BubbleGrad.values.length - 1);
    if (wallpaperBubbleGrad == v) return;
    wallpaperBubbleGrad = v;
    _sp.setInt('wallpaperBubbleGrad', v);
    themeCtl.setAccent(wallpaperColor, BubbleGrad.values[v]);
    bump();
  }

  void setWallpaperColor(int? argb) {
    wallpaperColor = argb;
    if (argb == null) {
      _sp.remove('wallpaperColor');
    } else {
      _sp.setInt('wallpaperColor', argb);
    }
    themeCtl.setAccent(argb, BubbleGrad.values[wallpaperBubbleGrad]);
    bump();
  }

  /// Sets or clears the wallpaper of one conversation. Null hands the chat back
  /// Persists a chat that something outside the store changed, such as a
  /// workspace binding picked in a menu.
  void saveChat(Chat c) {
    c.touch();
    _scheduleSave();
  }

  /// to the global choice, an empty string opts it out to the plain gradient.
  void setChatWallpaper(Chat c, String? path) {
    c.wallpaperPath = path;
    c.touch();
    _save();
    notifyListeners();
  }

  /// The language the user picked, or null to follow the device. MaterialApp
  /// takes this straight through, and the arb lookup handles the zh_Hant
  /// script on its own.
  Locale? get locale => switch (localeTag) {
        'en' => const Locale('en'),
        'zh' => const Locale('zh'),
        'zh_Hant' => const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        _ => null,
      };

  void setLocale(String? tag) {
    localeTag = tag;
    if (tag == null) {
      _sp.remove('locale');
    } else {
      _sp.setString('locale', tag);
    }
    bump();
  }

  /// Whether [tag] was skipped from the update sheet. An empty tag is never
  /// skipped, so a broken release payload cannot mute a later real one.
  bool isUpdateSkipped(String tag) => tag.isNotEmpty && skippedRelease == tag;

  /// Remembers [tag] so the automatic check stops nagging about it. A manual
  /// check from settings still shows it.
  void setSkippedRelease(String tag) {
    skippedRelease = tag.trim();
    if (skippedRelease.isEmpty) {
      _sp.remove('skippedRelease');
    } else {
      _sp.setString('skippedRelease', skippedRelease);
    }
  }

  // most recent first capped list
  List<String> _bump(List<String> l, String v, int cap) {
    final n = [v, ...l.where((e) => e != v)];
    return n.length > cap ? n.sublist(0, cap) : n;
  }

  void pushEmoji(String e) {
    recentEmoji = _bump(recentEmoji, e, 32);
    _sp.setStringList('recentEmoji', recentEmoji);
  }

  void addRecentSearch(String q) {
    final t = q.trim();
    if (t.isEmpty) return;
    recentSearch = _bump(recentSearch, t, 12);
    _sp.setStringList('recentSearch', recentSearch);
    notifyListeners();
  }

  void removeRecentSearch(String q) {
    recentSearch = recentSearch.where((e) => e != q).toList();
    _sp.setStringList('recentSearch', recentSearch);
    notifyListeners();
  }

  void clearRecentSearch() {
    recentSearch = [];
    _sp.setStringList('recentSearch', recentSearch);
    notifyListeners();
  }

Chat createChat(String name, String prompt, {String bio = '', String greeting = '', String emoji = '', String examples = '', String avatarPath = '', int? color, String modelProvider = '', String modelId = '', bool modelFallback = true, bool? thinking, bool? agent, bool clingy = false, int clingySilentMin = 90, bool clingyCap = false, int clingyMax = 3, bool clingyQuietOn = false, int clingyQuietStart = 1320, int clingyQuietEnd = 480, bool clingyUrgent = false, bool clingyUrgentCap = true, int clingyUrgentMax = 1, List<String>? skillIds, List<String>? worldBookIds, bool imageEnabled = false, String imageProvider = '', String imageModel = '', String imageSize = '', bool ttsEnabled = false, TtsEngine? ttsEngine, String ttsBaseUrl = '', String ttsModel = '', String ttsVoice = '', bool ttsAutoSpeak = false}) {
    final c = Chat(id: _id(), persona: Persona(name: name, prompt: prompt, color: color ?? name.hashCode.abs() % avatarColorCount, bio: bio, greeting: greeting, emoji: emoji, examples: examples, avatarPath: avatarPath, modelProvider: modelProvider, modelId: modelId, modelFallback: modelFallback, thinking: thinking, agent: agent, clingy: clingy, clingySilentMin: clingySilentMin, clingyCap: clingyCap, clingyMax: clingyMax, clingyQuietOn: clingyQuietOn, clingyQuietStart: clingyQuietStart, clingyQuietEnd: clingyQuietEnd, clingyUrgent: clingyUrgent, clingyUrgentCap: clingyUrgentCap, clingyUrgentMax: clingyUrgentMax, skillIds: skillIds, worldBookIds: worldBookIds, imageEnabled: imageEnabled, imageProvider: imageProvider, imageModel: imageModel, imageSize: imageSize, ttsEnabled: ttsEnabled, ttsEngine: ttsEngine, ttsBaseUrl: ttsBaseUrl, ttsModel: ttsModel, ttsVoice: ttsVoice, ttsAutoSpeak: ttsAutoSpeak));
    final greetingText = greeting.trim();
    if (greetingText.isNotEmpty) {
      c.msgs.add(Msg(id: _id(), out: false, text: greetingText, time: DateTime.now().millisecondsSinceEpoch));
      _dirtyIdsFallback.add(c.id);
    }
    _listen(c);
    chats.add(c);
    _dirtyIds.add(c.id);
    notifyListeners();
    _scheduleSave();
    return c;
  }

void editPersona(Chat c, String name, String prompt, {String? bio, String? greeting, String? emoji, String? examples, String? avatarPath, int? color, String? modelProvider, String? modelId, bool? modelFallback, bool? thinking, bool? agent, bool? clingy, int? clingySilentMin, bool? clingyCap, int? clingyMax, bool? clingyQuietOn, int? clingyQuietStart, int? clingyQuietEnd, bool? clingyUrgent, bool? clingyUrgentCap, int? clingyUrgentMax, List<String>? skillIds, List<String>? worldBookIds, bool clearSkillIds = false}) {
    c.persona
      ..name = name
      ..prompt = prompt;
    if (bio != null) c.persona.bio = bio;
    if (greeting != null) c.persona.greeting = greeting;
    if (examples != null) c.persona.examples = examples;
    if (emoji != null) c.persona.emoji = emoji;
    if (avatarPath != null) c.persona.avatarPath = avatarPath;
    if (color != null) c.persona.color = color;
    if (modelProvider != null) c.persona.modelProvider = modelProvider;
    if (modelId != null) c.persona.modelId = modelId;
    if (modelFallback != null) c.persona.modelFallback = modelFallback;
    if (thinking != null) c.persona.thinking = thinking;
    if (agent != null) c.persona.agent = agent;
    if (clingy != null) c.persona.clingy = clingy;
    if (clingySilentMin != null) c.persona.clingySilentMin = clingySilentMin;
    if (clingyCap != null) c.persona.clingyCap = clingyCap;
    if (clingyMax != null) c.persona.clingyMax = clingyMax;
    if (clingyQuietOn != null) c.persona.clingyQuietOn = clingyQuietOn;
    if (clingyQuietStart != null) c.persona.clingyQuietStart = clingyQuietStart;
    if (clingyQuietEnd != null) c.persona.clingyQuietEnd = clingyQuietEnd;
    if (clingyUrgent != null) c.persona.clingyUrgent = clingyUrgent;
    if (clingyUrgentCap != null) c.persona.clingyUrgentCap = clingyUrgentCap;
    if (clingyUrgentMax != null) c.persona.clingyUrgentMax = clingyUrgentMax;
    if (clearSkillIds) {
      c.persona.skillIds = null;
    } else if (skillIds != null) {
      c.persona.skillIds = skillIds;
    }
    if (worldBookIds != null) c.persona.worldBookIds = worldBookIds;
    c.touch();
  }

  /// Replaces the skill selection of one role. Null follows the global set.
  void setPersonaSkills(Chat c, List<String>? ids) {
    c.persona.skillIds = ids == null ? null : List<String>.from(ids);
    c.touch();
  }

  /// Replaces the drawing and speaking settings of one role.
  ///
  /// One call rather than ten setters because the card saves the whole
  /// section at once, and a half applied group would leave the persona
  /// claiming a channel it has no endpoint for.
  void setPersonaGen(
    Chat c, {
    required bool imageEnabled,
    required String imageProvider,
    required String imageModel,
    required String imageSize,
    required bool ttsEnabled,
    required TtsEngine? ttsEngine,
    required String ttsBaseUrl,
    required String ttsModel,
    required String ttsVoice,
    required bool ttsAutoSpeak,
  }) {
    c.persona
      ..imageEnabled = imageEnabled
      ..imageProvider = imageProvider
      ..imageModel = imageModel
      ..imageSize = imageSize
      ..ttsEnabled = ttsEnabled
      ..ttsEngine = ttsEngine
      ..ttsBaseUrl = ttsBaseUrl
      ..ttsModel = ttsModel
      ..ttsVoice = ttsVoice
      ..ttsAutoSpeak = ttsAutoSpeak;
    c.touch();
  }

  void deleteChat(Chat c) {
    stop(c);
    _unlisten(c);
    chats.remove(c);
    // the id itself is the work order: at flush time the chat is gone from
    // [chats], which is what turns the write into a row deletion
    _dirtyIds.add(c.id);
    notifyListeners();
    _scheduleSave();
  }

  void clearHistory(Chat c) {
    stop(c);
    c.msgs.clear();
    c.unread = 0;
    c.markedUnread = false;
    // Every captured index is now stale and the rows are gone, so the chat has
    // to take the full-rewrite path: there is no narrower statement of "all of
    // it changed".
    _dirtyIdsFallback.add(c.id);
    c.touch();
  }

  void deleteMsg(Chat c, Msg m) {
    c.msgs.remove(m);
    // Removing from the middle shifts every index after it, so the hooks are
    // re-pointed before the next flush reads them.
    //
    // The chat is also marked for a full rewrite *before* the touch, and that
    // order is load bearing: _reindex sets _hooked to the new length, so the
    // length check in _onChat would see no change and skip the fallback, and a
    // delete expressed only as a per-message dirty index cannot remove a row.
    // The row would survive the flush and the message would come back on the
    // next launch.
    _dirtyIdsFallback.add(c.id);
    _reindex(c);
    c.touch();
  }

  /// The native engine could not render a canvas card. Recording it on the
  /// message is what turns the failure into feedback: the transcript tells the
  /// model, which can resend a corrected card on its next turn.
  void canvasRenderFailed(Chat c, Msg m, String error) {
    final trimmed = error.length > 160 ? error.substring(0, 160) : error;
    if ('${m.data['renderError'] ?? ''}' == trimmed) return;
    m.data['renderError'] = trimmed;
    c.touch();
    if (kDebugMode) debugPrint('ParaStore: canvasRenderFailed [${m.kind.name}] $trimmed');
  }

  void togglePin(Chat c) {
    c.pinned = !c.pinned;
    c.touch();
  }

  void toggleMute(Chat c) {
    c.muted = !c.muted;
    c.touch();
  }

  void clearAll() {
    for (final c in [...chats]) {
      stop(c);
      c.msgs.clear();
      c.unread = 0;
      c.markedUnread = false;
      _dirtyIdsFallback.add(c.id);
      c.touch();
    }
  }

  // one outgoing message the reply is started by the caller
  Msg addOut(Chat c, {String text = '', MsgKind kind = MsgKind.text, Map<String, dynamic>? data, String? reply}) {
    final m = Msg(id: _id(), out: true, text: text.trim(), time: DateTime.now().millisecondsSinceEpoch, reply: reply, state: St.sending, kind: kind, data: data);
    c.msgs.add(m);
    _watch(m, c, c.msgs.length - 1);
    c.draft = '';
    c.touch();
    return m;
  }

  void send(Chat c, String text, {String? reply, MsgKind kind = MsgKind.text, Map<String, dynamic>? data}) {
    final t = text.trim();
    if (t.isEmpty && kind == MsgKind.text) return;
    if (humanOn) {
      humanInterrupt(c);
      humanOnUser(c, t);
    }
    addOut(c, text: t, kind: kind, data: data, reply: reply);
    _reply(c);
  }

  // a shop purchase: the effect lands on the persona state first so it is
  // genuinely in effect, then a gift card goes out as the user's message and
  // the model is told through the gift describe what happened and to react
  void sendGift(Chat c, {required String itemId, required String title, required String effect}) {
    switch (itemId) {
      case 'affection':
        c.human.adjust(affection: 10, reason: 'shop');
      case 'energy':
        c.human.adjust(energy: 30, reason: 'shop');
      case 'mood':
        c.human.adjust(mood: 20, reason: 'shop');
      case 'apology':
        // annoyance is one global dial, the card cools it to the minimum
        if (human != null) human!.settings.annoyScore = 1;
    }
    c.touch();
    human?.changed();
    if (humanOn) humanInterrupt(c);
    addOut(c, kind: MsgKind.gift, data: {'item': itemId, 'title': title, 'effect': effect});
    _reply(c);
  }

  // several attachments go out together and get a single answer
  void sendBatch(Chat c, List<({MsgKind kind, Map<String, dynamic> data, String text})> items, {String? reply}) {
    if (items.isEmpty) return;
    if (humanOn) {
      humanInterrupt(c);
      humanOnUser(c, items.map((e) => e.text).join(' '));
    }
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      addOut(c, text: it.text, kind: it.kind, data: it.data, reply: i == 0 ? reply : null);
    }
    _reply(c);
  }

  void retry(Chat c, Msg m) {
    if (m.state != St.failed) return;
    m.state = St.sending;
    c.touch();
    _reply(c);
  }

  void votePoll(Chat c, Msg m, int idx) {
    final d = m.data;
    if (d['closed'] == true) return;
    final votes = List<int>.from((d['votes'] as List?) ?? const []);
    var mine = List<int>.from((d['mine'] as List?) ?? const []);
    if (idx < 0 || idx >= votes.length) return;
    final multi = d['multi'] == true;
    final quiz = d['quiz'] == true;
    if (quiz && mine.isNotEmpty) return;
    if (multi) {
      if (mine.contains(idx)) {
        mine.remove(idx);
        votes[idx]--;
      } else {
        mine.add(idx);
        votes[idx]++;
      }
    } else {
      for (final i in mine) {
        votes[i]--;
      }
      if (mine.contains(idx)) {
        mine = [];
      } else {
        mine = [idx];
        votes[idx]++;
      }
    }
    d['votes'] = votes;
    d['mine'] = mine;
    c.touch();
    // an ask poll blocks its tool call until the answer lands. Single choice
    // closes on the first tap so one tap is one answer; multi choice only
    // stages the selection and waits for submitAskPoll, so several options
    // can be picked first. Non-ask polls keep the old toggle behaviour and
    // never touch the pending table.
    if (d['ask'] == true) {
      final multiAsk = d['multi'] == true;
      if (!multiAsk && mine.isNotEmpty) {
        d['closed'] = true;
        c.touch();
        _completeAsk(m);
      }
      return;
    }
  }

  /// Stages a custom text answer on an ask poll without closing it. The text
  /// rides in `data['custom']` so it persists with the chat like votes do.
  void setAskCustom(Chat c, Msg m, String text) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return;
    final t = text.trim();
    if (t.length > 500) {
      d['custom'] = t.substring(0, 500);
    } else {
      d['custom'] = t;
    }
    c.touch();
  }

  /// Submits an ask poll: closes the card and returns the answer to the
  /// blocked tool call. Needs at least one selected option or a custom text,
  /// unless the poll allows skipping (then use skipAskPoll instead).
  /// Returns false when there is nothing to submit yet.
  bool submitAskPoll(Chat c, Msg m) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return false;
    final mine = List<int>.from((d['mine'] as List?) ?? const []);
    final custom = '${d['custom'] ?? ''}'.trim();
    if (mine.isEmpty && custom.isEmpty) return false;
    d['closed'] = true;
    c.touch();
    _completeAsk(m);
    return true;
  }

  /// Skips an ask poll: closes the card and tells the blocked tool call the
  /// user passed. Always succeeds on an open ask card.
  void skipAskPoll(Chat c, Msg m) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return;
    d['skipped'] = true;
    d['closed'] = true;
    c.touch();
    _completeAsk(m);
  }

  /// Formats one ask answer for the model. Plain words rather than JSON: the
  /// chat models already read tool results as text, and a short sentence
  /// survives compaction better than a payload.
  String _askAnswerText(Msg m) {
    final d = m.data;
    if ('${d['skipped'] ?? ''}' == 'true' || d['skipped'] == true) {
      return 'The user skipped the question.';
    }
    final opts = List<String>.from((d['opts'] as List?) ?? const []);
    final mine = List<int>.from((d['mine'] as List?) ?? const []);
    final picked = [for (final i in mine) if (i >= 0 && i < opts.length) opts[i]];
    final custom = '${d['custom'] ?? ''}'.trim();
    if (picked.isEmpty && custom.isEmpty) return 'The user gave no answer.';
    final parts = <String>[];
    if (picked.isNotEmpty) parts.add('chose: ${picked.join(', ')}');
    if (custom.isNotEmpty) parts.add('wrote: $custom');
    return 'The user answered "${d['q'] ?? ''}" — ${parts.join('; ')}.';
  }

  /// Completes the pending ask wait for [m], if any. No-op for ordinary
  /// polls and for an ask that nobody is waiting on (a restart, a restored
  /// chat, or a vote that arrived after the wait already ended).
  void _completeAsk(Msg m) {
    final waiter = _askPending.remove(m.id);
    if (waiter == null || waiter.isCompleted) return;
    waiter.complete(_askAnswerText(m));
  }

  Future<String> _waitForPoll(Chat chat, Msg message, ConversationRun run) async {
    final waiter = Completer<String>();
    _askPending[message.id] = waiter;
    void wake() {
      final pending = _askPending.remove(message.id);
      if (pending == null || pending.isCompleted) return;
      message.data['closed'] = true;
      pending.complete('The user did not answer (cancelled).');
    }

    run.token.addListener(wake);
    try {
      return await waiter.future;
    } finally {
      run.token.removeListener(wake);
      _askPending.remove(message.id);
    }
  }

  /// Cancels every pending ask of one chat. Called on interrupt / stop /
  /// regenerate / clear so a blocked tool call never hangs a dead run.
  void cancelAskForChat(String chatId) {
    final ids = <String>[];
    for (final e in _askPending.entries) {
      // the message id is the key; find its chat by scanning once. Pending
      // tables are tiny (at most a few per chat), so no index is kept.
      ids.add(e.key);
    }
    if (ids.isEmpty) return;
    // only complete waits whose message belongs to this chat
    final c = chats.where((e) => e.id == chatId).firstOrNull;
    if (c == null) return;
    final mine = {for (final m in c.msgs) m.id};
    for (final id in ids) {
      if (!mine.contains(id)) continue;
      final waiter = _askPending.remove(id);
      if (waiter == null || waiter.isCompleted) continue;
      final m = c.byId(id);
      if (m != null) {
        m.data['closed'] = true;
      }
      waiter.complete('The user did not answer (cancelled).');
    }
    c.touch();
  }

  void regenerate(Chat c) {
    cancelAskForChat(c.id);
    if (humanOn) {
      // one answer is often several bubbles, all of them go
      humanInterrupt(c);
      while (c.msgs.isNotEmpty && !c.msgs.last.out && !c.msgs.last.service && !c.msgs.last.pinned) {
        c.msgs.removeLast();
      }
    }
    if (!humanOn && c.msgs.isNotEmpty && !c.msgs.last.out && !c.msgs.last.service) c.msgs.removeLast();
    while (c.msgs.isNotEmpty && c.msgs.last.service) {
      c.msgs.removeLast();
    }
    // The tail was truncated, so the surviving hooks still name the right rows
    // (only trailing indexes went away) but the deleted rows have to be dropped
    // from storage, which the full rewrite is the safe way to state.
    _dirtyIdsFallback.add(c.id);
    c.touch();
    _reply(c);
  }

  bool busy(Chat c) => _runs.containsKey(c.id);

  void stop(Chat c) {
    cancelAskForChat(c.id);
    if (humanOn) {
      humanInterrupt(c);
      return;
    }
    unawaited(_conversationWorkspace.closeExecSessions(c.id));
    _runs[c.id]?.token.cancel();
  }

  void _service(Chat c, String text) {
    c.msgs.add(Msg(id: _id(), out: false, text: text, time: DateTime.now().millisecondsSinceEpoch, service: true));
    c.touch();
  }

  // ------------------------------------------------------------ trace rows

  /// One step of the model's work, stored as a service message so it never
  /// reaches the model, never turns up in search and never shows up in a
  /// dialog preview, while still being part of the chat json the user can
  /// scroll back and open. The row is written when the step starts so the
  /// reading order is the real one: think, answer, call, answer again.
  Msg _trace(Chat c, Map<String, dynamic> data) {
    final m = Msg(id: _id(), out: false, text: '', time: DateTime.now().millisecondsSinceEpoch, service: true, kind: MsgKind.trace, data: data);
    c.msgs.add(m);
    return m;
  }

  /// The reasoning row currently being written into, if the last row of this
  /// run is still one. Reasoning that resumes after visible text opens a new
  /// row, the same way the chain already splits its reasoning blocks.
  Msg? _openThink;

  /// Reasoning of one pass. While the model is still writing, the row is open
  /// and the next delta lands in the same one, so a two minute think does not
  /// turn into two hundred rows.
  void traceThinking(Chat c, String delta) {
    if (delta.isEmpty) return;
    final open = _openThink;
    if (open == null || c.msgs.isEmpty || !identical(c.msgs.last, open)) {
      _openThink = _trace(c, {'type': 'think', 'body': '', 't0': _nowMs, 'state': 'run'});
    }
    final row = _openThink!;
    row.data['body'] = '${row.data['body'] ?? ''}$delta';
    // the thinking text arrives in small pieces, repainting on every one of
    // them would cost more than it shows
    final last = row.data['painted'] as int? ?? 0;
    if (_nowMs - last < 120) return;
    row.data['painted'] = _nowMs;
    c.touch();
  }

  /// Closes the open reasoning row and stamps how long it took. Called between
  /// passes and once at the end, so a run that dies mid think still leaves a
  /// finished row behind instead of a spinner that never stops.
  void endThinking(Chat c) {
    final row = _openThink;
    _openThink = null;
    if (row == null) return;
    row.data['state'] = 'ok';
    row.data['ms'] = _nowMs - (row.data['t0'] as int? ?? _nowMs);
    c.touch();
  }

  /// Opens a tool row. [mcp] is the server name when the call came from MCP,
  /// empty for the local tools, which is what separates the two in the ui.
  Msg traceTool(Chat c, ToolCallPart call, {String mcp = ''}) {
    endThinking(c);
    return _trace(c, {
      'type': 'tool',
      'tool': call.name,
      'mcp': mcp,
      'args': call.args,
      'result': '',
      // the chat a workspace tool needs in order to turn a model path back into
      // a file. Trace rows live inside the chat json, so this is redundant while
      // the chat is loaded and load bearing once one is rendered from history.
      'chatId': c.id,
      't0': _nowMs,
      'state': 'run',
    });
  }

  /// Writes the outcome of a tool row. The result is trimmed because a tool
  /// can hand back a megabyte of json and the row only ever shows a preview.
  void endTool(Chat c, Msg row, {required String result, required bool isError}) {
    row.data['state'] = isError ? 'err' : 'ok';
    row.data['result'] = result.length > 4000 ? '${result.substring(0, 4000)}…' : result;
    row.data['ms'] = _nowMs - (row.data['t0'] as int? ?? _nowMs);
    c.touch();
  }

  Future<ToolResultPart> _executeTool(Chat chat, ConversationRun run, ToolCallPart call, Map<String, HTool> tools) async {
    final hub = human;
    final show = agentFor(chat);
    final server = show && call.name.startsWith('mcp_')
        ? (hub?.mcp.tools.where((tool) => tool.key == call.name).firstOrNull?.serverName ?? '')
        : '';
    final row = show ? traceTool(chat, call, mcp: server) : null;
    run.toolRow = row;
    try {
      final result = await executeReplyTool(call, tools, permFor: hub?.permFor, askHandler: hub?.askHandler);
      final text = result.result;
      hub?.logTool('${chat.persona.name}: ${call.name}(${jsonEncode(call.args)}) -> ${text.length > 160 ? '${text.substring(0, 160)}…' : text}');
      if (row != null) endTool(chat, row, result: text, isError: result.isError);
      return result;
    } finally {
      run.toolRow = null;
    }
  }

  // move every pending outgoing message forward one state
  void _advance(Chat c, int from, int to) {
    var any = false;
    for (final m in c.msgs) {
      if (m.out && m.state == from) {
        m.state = to;
        any = true;
      }
    }
    if (any) c.touch();
  }

  String _stickerMeaning(String id) {
    final sticker = human?.stickers.byId(id);
    if (sticker == null || sticker.kind == StickerKind.emoji) return '';
    final emotion = sticker.emotion.isEmpty ? '?' : sticker.emotion;
    return ' means $emotion${sticker.tags.isEmpty ? '' : ' (${sticker.tags.take(4).join('/')})'}';
  }

  String _describe(Msg message) => describeConversationMessage(message, stickerMeaning: _stickerMeaning);

  List<HistoryItem> _historyItems(Chat chat) => conversationHistoryItems(
    chat.msgs,
    stickerMeaning: _stickerMeaning,
    describeCompanion: humanOn ? humanDescribe : null,
  );

  Future<List<ChatTurn>> _history(Chat chat) {
    final config = _ai;
    return buildConversationTurns(
      items: _historyItems(chat),
      messages: chat.msgs,
      checkpoint: config?.compactionOf(chat.id),
      capabilities: config == null ? const ModelCaps() : chainCaps(config.settings, chainFor(chat)),
      historyImages: config?.settings.historyImages ?? defaultHistoryImages,
      injectDepth: (turns) => _injectDepth(chat, turns),
      contextWindow: () {
        if (config == null) return null;
        final node = config.gateway.plan(nodes: chainFor(chat)).targets.firstOrNull?.node;
        return node == null ? null : config.gateway.contextWindowFor(node);
      },
    );
  }

  String _systemPrompt(Chat c) {
    final cfg = _ai;
    final card = personaFor(c);
    final base = buildSystemPrompt(
      PromptInput(
        personaName: c.persona.name,
        personaPrompt: c.persona.prompt,
        personaBio: c.persona.bio,
        personaExamples: c.persona.examples,
        userName: card.name,
        userBio: userBio,
        userDescription: expandMacros(card.description, c.persona.name, card.name),
        userPosition: card.position,
        replyMode: cfg?.settings.replyMode ?? ReplyMode.full,
      ),
    );
    // the world book wraps the persona definition: "before" is the world the
    // role stands in, "after" is what the role's state says about the moment
    final world = worldContextFor(c);
    final head = world.textFor(EntryPosition.beforeChar);
    final mid = world.textFor(EntryPosition.afterChar);
    var prompt = [
      if (head.isNotEmpty) head, base,
      if (mid.isNotEmpty) mid,
    ].join('\n\n');
    // the entries the model may refine itself, named by id so the tool call
    // has something to point at. Only listed when the user actually handed
    // some over, the same rule the skill block follows
    final editable = worldEditableBlock(c);
    if (editable.isNotEmpty) prompt = '$prompt\n\n$editable';
    final skillsBlock = skillFragmentFor(c);
    // the generative channels are announced the same way skills are: only when
    // the role actually has one, so a persona that never asked for them is not
    // told about a tool it cannot call
    final voice = _speech;
    final genBlock = cfg == null || voice == null ? '' : genCapabilityBlock(genPrefsFor(c, cfg.settings, voice));
    final extra = [
      if (skillsBlock.isNotEmpty) skillsBlock,
      if (genBlock.isNotEmpty) genBlock,
    ];
    final tail = world.textFor(EntryPosition.bottomNote);
    if (tail.isNotEmpty) extra.add(tail);
    if (extra.isEmpty) return prompt;
    return '$prompt\n\n${extra.join('\n\n')}';
  }

  /// The world book entries that fire for this chat right now.
  ///
  /// Both engines funnel through here rather than building their own context,
  /// so a book behaves the same whether the reply comes from the agent loop
  /// or the humanize pipeline. The scan window is the tail of the transcript
  /// the keyword entries are matched against, oldest last.
  WorldContext worldContextFor(Chat c, {List<String>? recentMessages}) {
    try {
      final books = worldBooks.resolve(c.persona.worldBookIds);
      if (books.isEmpty) return WorldContext();
      final messages = recentMessages ?? worldHistoryText(c);
      if (messages.isEmpty && books.every((b) => b.entries.every((e) => !e.constant))) return WorldContext();
      return WorldInjector.evaluate(
        books,
        recentMessages: messages,
        rng: Random(WorldInjector.seedFor(c.id, c.human.turn)),
        budgetChars: worldBooks.budgetChars,
      ).context;
    } catch (_) {
      // a broken book must never take the reply down with it
      return WorldContext();
    }
  }

  /// The entries this role's books let the model edit itself, or empty when
  /// the user handed none over.
  ///
  /// Listed by id rather than by title: the tool takes an id, and an id the
  /// model has to reconstruct from a comment is an id it will get wrong.
  String worldEditableBlock(Chat c) {
    try {
      final ids = c.persona.worldBookIds;
      if (ids == null || ids.isEmpty) return '';
      final rows = <String>[];
      for (final book in worldBooks.resolve(ids)) {
        for (final e in book.entries) {
          if (!e.aiEditable || !e.enabled || e.content.trim().isEmpty) continue;
          rows.add('- ${e.id}: ${e.comment.trim().isEmpty ? book.name : e.comment.trim()}');
        }
      }
      if (rows.isEmpty) return '';
      return [
        '# Your own world book notes',
        'The user lets you refine these entries of the world book yourself, one small adjustment at a time, by calling update_world_entry. Keep each change in the spirit of what it already says.',
        rows.join('\n'),
      ].join('\n');
    } catch (_) {
      return '';
    }
  }

  /// The transcript as a flat list of message bodies, oldest last, for the
  /// keyword scan. Capped so a long chat cannot turn every scan into a walk
  /// over thousands of rows.
  List<String> worldHistoryText(Chat c, {int max = 40}) {
    final real = c.msgs.where((m) => !m.service && m.text.trim().isNotEmpty).toList();
    final start = real.length > max ? real.length - max : 0;
    return [for (var i = start; i < real.length; i++) real[i].text];
  }

  /// Skills this chat's role sees, after the global enable switches and the
  /// role's own selection. Empty when the store has none enabled for it.
  List<Skill> skillsFor(Chat c) {
    try {
      return skills.resolveFor(c.persona.skillIds);
    } catch (_) {
      return const [];
    }
  }

  /// Whether the next reply will offer the skill reader tool. The listing
  /// is only injected when the tool is there to fetch with: a list the
  /// model cannot open is noise, not help.
  bool _skillsOffered(Chat c) {
    if (skillsFor(c).isEmpty) return false;
    if (humanOn) return true;
    return agentFor(c);
  }

  /// The `<available_skills>` block for one chat, or empty when there is
  /// nothing to offer. Synchronous on purpose: the records live in memory
  /// after load, so every reply path (plain, agent, humanized) shares it
  /// through [_systemPrompt] without turning async.
  String skillFragmentFor(Chat c) {
    if (!_skillsOffered(c)) return '';
    final list = skillsFor(c);
    if (list.isEmpty) return '';
    try {
      return buildAvailableSkillsFragment(list);
    } catch (_) {
      return '';
    }
  }

  /// The dedicated skill reader. Unlike the workspace file tools it needs
  /// no binding: skills live under the app directory and are readable in
  /// every chat that lists them. A successful read counts as a use so the
  /// listing can put frequently used skills first.
  HTool? skillToolFor(Chat c) {
    if (skillsFor(c).isEmpty) return null;
    return HTool(
      'read_skill',
      'Read an installed skill by its id and follow the returned instructions. Call it before doing a task that matches a skill description.',
      {
        'skill': {'type': 'string', 'description': 'Skill id as listed in <available_skills>, for example "pdf-tools".'},
      },
      (a) async {
        final raw = a['skill'] ?? a['id'] ?? a['name'] ?? '';
        final id = '$raw'.trim();
        if (id.isEmpty) {
          final ids = skillsFor(c).map((s) => s.id).join(', ');
          return 'Error: skill is required. Available: $ids.';
        }
        final body = await skills.readSkill(id);
        if (body == null) {
          final ids = skillsFor(c).map((s) => s.id).join(', ');
          return 'Error: no enabled skill named "$id". Available: $ids.';
        }
        return body;
      },
      required: const ['skill'],
    );
  }

  /// SillyTavern in-chat depth injection, the equivalent of setExtensionPrompt
  /// with IN_CHAT. The turn lands `depth` messages back from the newest one and
  /// carries no sourceId, so the attachment rebuild below passes it through.
  ///
  /// The world book's at-depth entries ride the same mechanism: they are the
  /// same kind of turn, decided by the same knob, and two separate inserters
  /// would only disagree about the index.
  void _injectDepth(Chat c, List<ChatTurn> turns) {
    final card = personaFor(c);
    if (card.position == PersonaPosition.atDepth) {
      injectPersonaDepth(
        turns,
        expandMacros(card.description, c.persona.name, card.name),
        depth: card.depth,
        role: card.role,
      );
    }
    try {
      for (final spec in worldContextFor(c).turns()) {
        injectPersonaDepth(
          turns,
          spec.text,
          depth: spec.depth,
          role: switch (spec.roleName) {
            'user' => PersonaRole.user,
            'assistant' => PersonaRole.assistant,
            _ => PersonaRole.system,
          },
        );
      }
    } catch (_) {
      // a broken book must not take the history down with it
    }
  }

  ConversationCompaction _compactionFor(Chat chat) => ConversationCompaction(
    chatId: chat.id,
    config: () => _ai,
    nodes: () => chainFor(chat),
    systemPrompt: () => _systemPrompt(chat),
    historyItems: () => _historyItems(chat),
    history: () => _history(chat),
  );

  Future<List<ChatTurn>> _preparedHistory(Chat chat, String system, {AiCancel? cancel}) =>
      _compactionFor(chat).prepare(system, cancel: cancel);

  Future<List<ChatTurn>?> _compact(Chat chat, ChainNode? fallback, {AiCancel? cancel}) =>
      _compactionFor(chat).compact(fallback, cancel: cancel);

  Future<CompactionReport> compactForTest(Chat chat) => _compactionFor(chat).inspect();

  Future<void> _reply(Chat chat) async {
    if (busy(chat)) return;
    if (humanOn) {
      await humanReply(chat);
      return;
    }
    final model = _modelFor(chat);
    final unavailable = model == null ? L10n.current.aiSummaryNoNodes : model.unavailableReason();
    if (unavailable != null || model == null) {
      _advance(chat, St.sending, St.failed);
      _service(chat, unavailable ?? L10n.current.aiSummaryNoNodes);
      return;
    }

    final run = ConversationRun();
    _runs[chat.id] = run;
    chat.touch();
    _advance(chat, St.sending, St.sent);

    final settings = aiConfig.settings;
    final agent = agentFor(chat);
    final pacing = settings.replyMode == ReplyMode.character ? CharacterPacing(
      stripMarkdown: settings.stripMarkdownInCharacterMode,
      firstBubbleDelayMs: settings.firstBubbleDelayMs,
      bubbleGapScale: settings.bubbleGapScale,
      jitter: settings.pacingJitter,
    ) : null;

    try {
      await runPlainReply(
        chat: chat,
        model: model,
        cancel: run.token,
        maxPass: agent ? agentMaxPass : 1,
        prepare: () => _preparePlainReply(chat, run, agent: agent),
        compact: (node) => _compact(chat, node, cancel: run.token),
        executeTool: (call, tool) => _executeTool(chat, run, call, tool),
        append: (text, {required streaming}) => _appendReply(chat, text, streaming: streaming),
        advance: (from, to) => _advance(chat, from, to),
        notice: (text) => _service(chat, text),
        endReasoning: () => endThinking(chat),
        onReasoning: thinkingFor(chat) ? (delta) => traceThinking(chat, delta) : null,
        pacing: pacing,
      );
    } finally {
      for (final message in chat.msgs.where((message) => message.streaming)) {
        message.streaming = false;
        streams.drop(message.id);
      }
      _advance(chat, St.sending, St.sent);
      chat.typing = false;
      _runs.remove(chat.id);
      unawaited(_conversationWorkspace.closeExecSessions(chat.id));
      chat.touch();
      _dirtyIdsFallback.add(chat.id);
      _save();
    }
  }

  Future<PreparedReply> _preparePlainReply(Chat chat, ConversationRun run, {required bool agent}) async {
    var tools = const <HTool>[];
    final String system;
    if (agent) {
      final mode = _agentForRun(chat, run);
      final workspaceTools = await wsTools(chat, run);
      final skillTool = skillToolFor(chat);
      tools = mode.tools(workspaceTools: workspaceTools, skillTool: skillTool);
      final workspacePrompt = await wsPrompt(chat);
      system = mode.systemPrompt(
        _systemPrompt(chat),
        workspacePrompt: workspacePrompt,
        workspaceToolCount: wsLocalToolCount(chat),
        skillTool: skillTool,
      );
    } else {
      system = _systemPrompt(chat);
    }
    final turns = await _preparedHistory(chat, system, cancel: run.token);
    return (system: system, turns: turns, tools: tools);
  }

  AgentMode _agentForRun(Chat chat, ConversationRun run) => AgentMode(
    clock: () => (nowMs: _nowMs, lastUserAt: chat.human.lastUserAt, lastAiAt: chat.human.lastAiAt),
    askPoll: (question, options, {required multi}) {
      final message = Msg(id: _id(), out: false, text: '', time: _nowMs, kind: MsgKind.poll, data: {
        'q': question,
        'opts': options,
        'votes': List<int>.filled(options.length, 0),
        'mine': <int>[],
        'multi': multi,
        'quiz': false,
        'anon': true,
        'ask': true,
        'closed': false,
      });
      chat.msgs.add(message);
      chat.touch();
      return _waitForPoll(chat, message, run);
    },
    fetchPage: (url, {required headers}) async {
      final response = await http.get(url, headers: headers);
      return (statusCode: response.statusCode, body: response.body);
    },
    mcpTools: () {
      final hub = human;
      if (hub == null) return const [];
      return [for (final tool in hub.mcp.tools) AgentMcpTool(
        key: tool.key,
        serverId: tool.serverId,
        serverName: tool.serverName,
        description: tool.description,
        schema: tool.schema,
        run: (args) => hub.mcp.call(tool, args),
      )];
    },
    mcpServers: () {
      final hub = human;
      if (hub == null) return const [];
      return [for (final server in hub.mcpServers) AgentMcpServerInfo(
        id: server.id,
        name: server.name,
        enabled: server.enabled,
        error: hub.mcp.errors[server.id],
      )];
    },
  );

  Msg _appendReply(Chat chat, String text, {required bool streaming}) {
    final message = Msg(id: _id(), out: false, text: text, time: _nowMs, streaming: streaming);
    if (haptics) HapticFeedback.lightImpact();
    chat.msgs.add(message);
    _watch(message, chat, chat.msgs.length - 1);
    if (openId != chat.id) chat.unread++;
    return message;
  }
}

class _StoreBackupHost implements BackupHost {
  _StoreBackupHost(this._s);
  final Store _s;

  @override
  SharedPreferences get prefs => _s._sp;
  @override
  List<Chat> get chats => _s.chats;
  @override
  List<UserPersona> get personas => _s.personas;
  @override
  HumanHub? get human => _s.human;
  @override
  AiConfig? get ai => _s._ai;
  @override
  SpeechConfig? get speech => _s._speech;
  @override
  bool get loadReliable => _s.loadReliable;
  @override
  bool get onboarded => _s.onboarded;

  @override
  Map<String, dynamic> exportSettings() => {
        'dark': _s.dark,
        'textSize': _s.textSize,
        'bubbleRadius': _s.bubbleRadius,
        'haptics': _s.haptics,
        'countMuted': _s.countMuted,
        'showThinking': _s.showThinking,
        'agentMode': _s.agentMode,
        'agentMaxPass': _s.agentMaxPass,
        'userBio': _s.userBio,
        'locale': _s.localeTag,
        'wallpaperPath': _s.wallpaperPath,
        'wallpaperBlur': _s.wallpaperBlur,
        'wallpaperBubbleGrad': _s.wallpaperBubbleGrad,
        'wallpaperColor': _s.wallpaperColor,
      };

  @override
  int applySettings(Map<String, dynamic> settings, {required bool merge}) {
    var n = 0;
    bool keep(String pref) => merge && _s._sp.containsKey(pref);
    void put<T>(String key, T value, void Function(T) apply, String pref) {
      if (keep(pref)) return;
      final v = settings[key];
      if (v is T && !(merge && v == value)) {
        apply(v);
        n++;
      }
    }

    put('dark', _s.dark, _s.setDark, 'dark');
    put('textSize', _s.textSize, _s.setTextSize, 'textSize');
    put('bubbleRadius', _s.bubbleRadius, _s.setRadius, 'radius');
    put('haptics', _s.haptics, _s.setHaptics, 'haptics');
    put('countMuted', _s.countMuted, _s.setCountMuted, 'countMuted');
    put('showThinking', _s.showThinking, _s.setShowThinking, 'showThinking');
    put('agentMode', _s.agentMode, _s.setAgentMode, 'agentMode');
    put('agentMaxPass', _s.agentMaxPass, _s.setAgentMaxPass, 'agentMaxPass');
    put('userBio', _s.userBio, (v) => _s.setProfile(bio: v), 'userBio');
    final locale = settings['locale'];
    final wantedLocale = locale is String && locale.isNotEmpty ? locale : null;
    if (!keep('locale') &&
        !(merge && (wantedLocale == null || wantedLocale == _s.localeTag)) &&
        (locale is String ||
            (settings.containsKey('locale') && locale == null))) {
      _s.setLocale(wantedLocale);
      n++;
    }
    if (!keep('wallpaper')) {
      final wallpaper = settings['wallpaperPath'];
      if (!(merge && wallpaper is String && wallpaper.isEmpty)) {
        put('wallpaperPath', _s.wallpaperPath, _s.setWallpaper, 'wallpaper');
      }
      put('wallpaperBlur', _s.wallpaperBlur, _s.setWallpaperBlur,
          'wallpaperBlur');
      put('wallpaperBubbleGrad', _s.wallpaperBubbleGrad,
          _s.setWallpaperBubbleGrad, 'wallpaperBubbleGrad');
      final wc = settings['wallpaperColor'];
      final wantedColor = wc is int && wc != 0 ? wc : null;
      if (!keep('wallpaperColor') &&
          !(merge &&
              (wantedColor == null || wantedColor == _s.wallpaperColor)) &&
          (wc is int ||
              (settings.containsKey('wallpaperColor') && wc == null))) {
        _s.setWallpaperColor(wantedColor);
        n++;
      }
    }
    return n;
  }

  @override
  void upsertRestoredChat(Chat chat) {
    final at = _s.chats.indexWhere((e) => e.id == chat.id);
    if (at >= 0) {
      _s._unlisten(_s.chats[at]);
      _s.chats[at] = chat;
    } else {
      _s.chats.add(chat);
    }
    _s._listen(chat);
  }

  @override
  void savePersonas() => _s._savePersonas();
  @override
  void chatsChanged() => _s.chatsChanged();
  @override
  void bump({bool dataChanged = true}) => _s.bump(dataChanged: dataChanged);
}

class StoreScope extends InheritedNotifier<Store> {
  const StoreScope({super.key, required Store store, required super.child}) : super(notifier: store);
}

extension StoreX on BuildContext {
  Store get store => Store.of(this);
}


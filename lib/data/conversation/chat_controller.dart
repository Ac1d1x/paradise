import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/perf.dart';
import '../../core/theme.dart' show avatarColorCount;
import '../../l10n/x.dart';
import '../ai/compaction.dart';
import '../ai/content.dart';
import '../ai/conversation_compaction.dart';
import '../ai/conversation_model.dart';
import '../ai/prompt.dart';
import '../ai/provider_model.dart';
import '../db.dart';
import '../gen_prefs.dart';
import '../models.dart';
import '../persona/persona_store.dart';
import '../settings/store_settings.dart';
import '../skills/skill.dart';
import '../skills/skill_prompt.dart';
import '../skills/skill_store.dart';
import '../world_book/injector.dart';
import '../world_book/migrate.dart';
import '../world_book/world_book.dart';
import '../world_book/world_store.dart';
import 'chat_host.dart';
import 'conversation_history.dart';
import 'reply_run.dart';
import 'reply_pipeline.dart';
import 'reply_sink.dart';
import 'reply_tool.dart';
import 'trace_store.dart';

/// The chat transcript runtime: list CRUD, message rows, persistence and the
/// plain/agent reply loop.
///
/// It is a composition target, not a Store extension. Humanization, Agent
/// prompt assembly, workspace execution and MCP arrive through
/// [ChatRuntimeHost], which keeps this module on the conversation side of the
/// dependency graph.
class ChatController {
  ChatController({
    required this.prefs,
    required this.personas,
    required this.settings,
    required this.traces,
    required this.skills,
    required this.worldBooks,
    required this.host,
    required this.nextId,
  });

  final SharedPreferences prefs;
  final PersonaStore personas;
  final StoreSettings settings;
  final TraceStore traces;
  final SkillStore skills;
  final WorldStore worldBooks;
  final ChatRuntimeHost host;
  final String Function() nextId;

  final List<Chat> chats = [];
  final Map<String, ConversationRun> runs = {};
  final Map<String, Timer> _replyTimers = {};
  String? _worldCacheKey;
  WorldContext? _worldCache;
  final StreamBus streams = StreamBus();

  ChatDb? _db;
  final Set<String> _dirtyIds = {};
  final Map<String, Set<int>> _dirtyMsgs = {};
  final Set<String> _dirtyIdsFallback = {};
  final Map<Chat, VoidCallback> _chatListeners = {};
  final Map<Chat, int> _hooked = {};
  final Map<String, int> _chatOrd = {};

  int get maxOrd => _chatOrd.values.fold(-1, (a, b) => a > b ? a : b);

  bool get loadReliable => _loadReliable;
  bool _loadReliable = true;

  int get nowMs => DateTime.now().millisecondsSinceEpoch;

  // --------------------------------------------------------------- loading

  /// The chat list, from SQLite when there is a database and from the
  /// SharedPreferences blob when there is not.
  Future<void> loadChats({String? dbPath}) async {
    final raw = prefs.getString('chats');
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
          reliable = false;
        }
        for (var i = 0; i < chats.length; i++) {
          _chatOrd.putIfAbsent(chats[i].id, () => i);
        }
        for (final c in chats) {
          try {
            c.msgs.addAll(
                await _db!.loadMsgs(c.id, onSkipped: (_) => reliable = false));
          } catch (_) {
            reliable = false;
          }
        }
      } catch (_) {
        _db = null;
        chats.clear();
        _chatOrd.clear();
        reliable = false;
      }
    }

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
      listenChat(c);
    }
    await _migrateCharacterCards();
  }

  Future<void> _migrateCharacterCards() async {
    var moved = 0;
    for (final c in chats) {
      final raw = c.human.legacyCard;
      if (raw == null || LegacyCardSheet.isEmpty(raw)) continue;
      try {
        final entries =
            LegacyCardSheet.entries(raw, newEntryId: worldBooks.newEntryId);
        if (entries.isEmpty) continue;
        final name = c.persona.name.trim().isEmpty
            ? 'Character card'
            : c.persona.name.trim();
        final book = await worldBooks.create(name: name, entries: entries);
        c.persona.worldBookIds = [...?c.persona.worldBookIds, book.id];
      } catch (_) {
        continue;
      }
      c.human.legacyCard = null;
      moved++;
    }
    if (moved > 0) {
      for (final c in chats) {
        if (c.persona.worldBookIds != null) _onChat(c);
      }
      host.bump();
    }
  }

  Future<bool> _migrateBlob(String? raw) async {
    if (raw is! String) return true;
    List decoded;
    try {
      decoded = jsonDecode(raw) as List;
    } catch (_) {
      return false;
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
      return false;
    }
    if (!readable || migrated != valid) return false;
    if (!await prefs.remove('chats')) return false;
    return true;
  }

  Future<void> shutdownForReplace() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    for (final timer in _replyTimers.values) {
      timer.cancel();
    }
    _replyTimers.clear();
    for (final c in chats) {
      unlistenChat(c);
    }
    try {
      await _db?.close();
    } catch (_) {}
    _db = null;
  }

  // ---------------------------------------------------------- list utilities

  List<Chat> get sorted {
    final l = [...chats];
    l.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.lastTime.compareTo(a.lastTime);
    });
    return l;
  }

  int unreadOf(Chat c) => c.unread > 0 ? c.unread : (c.markedUnread ? 1 : 0);

  int get totalUnread => chats
      .where((c) => settings.countMuted || !c.muted)
      .fold(0, (a, c) => a + c.unread);

  int get attachBytes {
    var n = 0;
    for (final c in chats) {
      for (final m in c.msgs) {
        n += (m.data['size'] as num?)?.toInt() ?? 0;
      }
    }
    return n;
  }

  void clearMedia() {
    for (final c in chats) {
      c.msgs.removeWhere((m) =>
          m.kind == MsgKind.photo ||
          m.kind == MsgKind.video ||
          m.kind == MsgKind.file ||
          m.kind == MsgKind.music);
      c.touch();
    }
  }

  List<(Chat, Msg)> searchAll(String q,
      {Chat? only, bool Function(Msg)? where}) {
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

  // ------------------------------------------------------------ persistence

  void _onChat(Chat c) {
    _dirtyIds.add(c.id);
    if ((_hooked[c] ?? -1) != c.msgs.length) {
      _dirtyIdsFallback.add(c.id);
      _reindex(c);
    }
    host.bump();
    scheduleSave();
  }

  void _onMsg(Chat c, Msg m, int i) {
    _dirtyIds.add(c.id);
    if (i < 0 || i >= c.msgs.length || !identical(c.msgs[i], m)) {
      _dirtyIdsFallback.add(c.id);
    } else {
      (_dirtyMsgs[c.id] ??= <int>{}).add(i);
      streams.bump(m.id);
    }
    scheduleSave();
  }

  void listenChat(Chat c) {
    if (_chatListeners.containsKey(c)) return;
    final fn = () => _onChat(c);
    _chatListeners[c] = fn;
    c.addListener(fn);
    _reindex(c);
  }

  void unlistenChat(Chat c) {
    final fn = _chatListeners.remove(c);
    if (fn != null) c.removeListener(fn);
    for (final m in c.msgs) {
      m.onChange = null;
    }
    _dirtyMsgs.remove(c.id);
    _dirtyIdsFallback.remove(c.id);
    _hooked.remove(c);
  }

  void watch(Msg m, Chat c, [int? at]) {
    final i = at ?? c.msgs.indexOf(m);
    m.onChange = (_) => _onMsg(c, m, i);
  }

  void _reindex(Chat c) {
    for (var i = 0; i < c.msgs.length; i++) {
      watch(c.msgs[i], c, i);
    }
    _hooked[c] = c.msgs.length;
  }

  static const _flushMinInterval = Duration(milliseconds: 250);
  static const _flushIdle = Duration(milliseconds: 400);

  DateTime? _lastSaveAt;
  Timer? _saveTimer;
  Future<void> _writes = Future<void>.value();

  void scheduleSave() {
    host.backupDirty();
    if (_saveTimer?.isActive ?? false) return;
    final last = _lastSaveAt;
    var wait = _flushIdle;
    if (last != null) {
      final since = DateTime.now().difference(last);
      if (since < _flushMinInterval) wait = _flushMinInterval - since;
    }
    _saveTimer = Timer(wait, save);
  }

  void chatsChanged() {
    _dirtyIds.addAll(chats.map((e) => e.id));
    _dirtyIdsFallback.addAll(chats.map((e) => e.id));
    host.bump();
    scheduleSave();
  }

  void save() {
    _lastSaveAt = DateTime.now();
    final db = _db;
    if (db == null) {
      prefs.setString(
          'chats', jsonEncode(chats.map((e) => e.toJson()).toList()));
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

  Future<void> _saveChats(ChatDb db, List<String> ids,
      Map<String, Set<int>> dirty, Set<String> fallback) async {
    _writes = _writes.then((_) => _saveChatsNow(db, ids, dirty, fallback));
    return _writes;
  }

  Future<void> _saveChatsNow(ChatDb db, List<String> ids,
      Map<String, Set<int>> dirty, Set<String> fallback) async {
    for (final id in ids) {
      final at = chats.indexWhere((e) => e.id == id);
      try {
        if (at < 0) {
          _chatOrd.remove(id);
          await db.deleteChat(id);
        } else {
          final c = chats[at];
          _chatOrd[id] ??= maxOrd + 1;
          final rows =
              fallback.contains(id) ? null : (dirty[id] ?? const <int>{});
          await db.saveChat(c, _chatOrd[id]!, msgs: c.msgs, dirty: rows);
        }
      } catch (_) {}
    }
  }

  void saveChat(Chat c) {
    c.touch();
    scheduleSave();
  }

  void setChatWallpaper(Chat c, String? path) {
    c.wallpaperPath = path;
    c.touch();
    save();
    host.bump();
  }

  // --------------------------------------------------------------- chat CRUD

  Chat createChat(
    String name,
    String prompt, {
    String bio = '',
    String greeting = '',
    String emoji = '',
    String examples = '',
    String avatarPath = '',
    int? color,
    String modelProvider = '',
    String modelId = '',
    bool modelFallback = true,
    bool? thinking,
    bool? agent,
    bool? processDetails,
    bool? showToolCalls,
    bool clingy = false,
    int clingySilentMin = 90,
    bool clingyCap = false,
    int clingyMax = 3,
    bool clingyQuietOn = false,
    int clingyQuietStart = 1320,
    int clingyQuietEnd = 480,
    bool clingyUrgent = false,
    bool clingyUrgentCap = true,
    int clingyUrgentMax = 1,
    List<String>? skillIds,
    List<String>? worldBookIds,
    bool imageEnabled = false,
    String imageProvider = '',
    String imageModel = '',
    String imageSize = '',
    bool ttsEnabled = false,
    TtsEngine? ttsEngine,
    String ttsBaseUrl = '',
    String ttsModel = '',
    String ttsVoice = '',
    bool ttsAutoSpeak = false,
  }) {
    final c = Chat(
      id: nextId(),
      persona: Persona(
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
        thinking: thinking,
        agent: agent,
        processDetails: processDetails,
        showToolCalls: showToolCalls,
        clingy: clingy,
        clingySilentMin: clingySilentMin,
        clingyCap: clingyCap,
        clingyMax: clingyMax,
        clingyQuietOn: clingyQuietOn,
        clingyQuietStart: clingyQuietStart,
        clingyQuietEnd: clingyQuietEnd,
        clingyUrgent: clingyUrgent,
        clingyUrgentCap: clingyUrgentCap,
        clingyUrgentMax: clingyUrgentMax,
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
        ttsAutoSpeak: ttsAutoSpeak,
      ),
    );
    final greetingText = greeting.trim();
    if (greetingText.isNotEmpty) {
      c.msgs.add(Msg(
          id: nextId(),
          out: false,
          text: greetingText,
          time: DateTime.now().millisecondsSinceEpoch));
      _dirtyIdsFallback.add(c.id);
    }
    listenChat(c);
    chats.add(c);
    _dirtyIds.add(c.id);
    host.bump();
    scheduleSave();
    return c;
  }

  void editPersona(
    Chat c,
    String name,
    String prompt, {
    String? bio,
    String? greeting,
    String? emoji,
    String? examples,
    String? avatarPath,
    int? color,
    String? modelProvider,
    String? modelId,
    bool? modelFallback,
    bool? thinking,
    bool? agent,
    bool? processDetails,
    bool? showToolCalls,
    bool? clingy,
    int? clingySilentMin,
    bool? clingyCap,
    int? clingyMax,
    bool? clingyQuietOn,
    int? clingyQuietStart,
    int? clingyQuietEnd,
    bool? clingyUrgent,
    bool? clingyUrgentCap,
    int? clingyUrgentMax,
    List<String>? skillIds,
    List<String>? worldBookIds,
    bool clearSkillIds = false,
  }) {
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
    if (processDetails != null) c.persona.processDetails = processDetails;
    if (showToolCalls != null) c.persona.showToolCalls = showToolCalls;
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

  void setPersonaSkills(Chat c, List<String>? ids) {
    c.persona.skillIds = ids == null ? null : List<String>.from(ids);
    c.touch();
  }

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
    unlistenChat(c);
    chats.remove(c);
    _dirtyIds.add(c.id);
    host.bump();
    scheduleSave();
  }

  void clearHistory(Chat c) {
    stop(c);
    c.msgs.clear();
    c.unread = 0;
    c.markedUnread = false;
    _dirtyIdsFallback.add(c.id);
    c.touch();
  }

  void deleteMsg(Chat c, Msg m) {
    c.msgs.remove(m);
    _dirtyIdsFallback.add(c.id);
    _reindex(c);
    c.touch();
  }

  void canvasRenderFailed(Chat c, Msg m, String error) {
    final trimmed = error.length > 160 ? error.substring(0, 160) : error;
    if ('${m.data['renderError'] ?? ''}' == trimmed) return;
    m.data['renderError'] = trimmed;
    c.touch();
    if (kDebugMode)
      debugPrint('ParaStore: canvasRenderFailed [${m.kind.name}] $trimmed');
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

  Msg addOut(Chat c,
      {String text = '',
      MsgKind kind = MsgKind.text,
      Map<String, dynamic>? data,
      String? reply}) {
    final m = Msg(
        id: nextId(),
        out: true,
        text: text.trim(),
        time: DateTime.now().millisecondsSinceEpoch,
        reply: reply,
        state: St.sending,
        kind: kind,
        data: data);
    c.msgs.add(m);
    watch(m, c, c.msgs.length - 1);
    c.draft = '';
    c.touch();
    return m;
  }

  void send(Chat c, String text,
      {String? reply,
      MsgKind kind = MsgKind.text,
      Map<String, dynamic>? data}) {
    final t = text.trim();
    if (t.isEmpty && kind == MsgKind.text) return;
    final active = runs[c.id];
    if (active != null && active.steerable) {
      if (host.humanOn) host.humanOnUser(c, t);
      active.steeringQueue.add(t);
      addOut(c, text: t, kind: kind, data: data, reply: reply);
      return;
    }
    if (host.humanOn) {
      host.humanInterrupt(c);
      host.humanOnUser(c, t);
    }
    addOut(c, text: t, kind: kind, data: data, reply: reply);
    _replyAfterInbound(c);
  }

  void sendBatch(Chat c,
      List<({MsgKind kind, Map<String, dynamic> data, String text})> items,
      {String? reply}) {
    if (items.isEmpty) return;
    final active = runs[c.id];
    if (active != null && active.steerable) {
      final joiner =
          items.map((e) => e.text).where((e) => e.isNotEmpty).join(' ');
      if (host.humanOn) host.humanOnUser(c, joiner);
      if (joiner.isNotEmpty) active.steeringQueue.add(joiner);
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        addOut(c,
            text: it.text,
            kind: it.kind,
            data: it.data,
            reply: i == 0 ? reply : null);
      }
      return;
    }
    if (host.humanOn) {
      host.humanInterrupt(c);
      host.humanOnUser(c, items.map((e) => e.text).join(' '));
    }
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      addOut(c,
          text: it.text,
          kind: it.kind,
          data: it.data,
          reply: i == 0 ? reply : null);
    }
    _replyAfterInbound(c);
  }

  void retry(Chat c, Msg m) {
    if (m.state != St.failed) return;
    m.state = St.sending;
    c.touch();
    replyTo(c);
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
    if (d['ask'] == true) {
      final multiAsk = d['multi'] == true;
      if (!multiAsk && mine.isNotEmpty) {
        d['closed'] = true;
        c.touch();
        traces.completeAsk(m);
      }
      return;
    }
  }

  void setAskCustom(Chat c, Msg m, String text) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return;
    final t = text.trim();
    d['custom'] = t.length > 500 ? t.substring(0, 500) : t;
    c.touch();
  }

  bool submitAskPoll(Chat c, Msg m) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return false;
    final mine = List<int>.from((d['mine'] as List?) ?? const []);
    final custom = '${d['custom'] ?? ''}'.trim();
    if (mine.isEmpty && custom.isEmpty) return false;
    d['closed'] = true;
    c.touch();
    traces.completeAsk(m);
    return true;
  }

  void skipAskPoll(Chat c, Msg m) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return;
    d['skipped'] = true;
    d['closed'] = true;
    c.touch();
    traces.completeAsk(m);
  }

  void cancelAskForChat(String chatId) => traces.cancelForChat(chats, chatId);

  void regenerate(Chat c) {
    cancelAskForChat(c.id);
    if (host.humanOn) {
      host.humanInterrupt(c);
      while (c.msgs.isNotEmpty &&
          !c.msgs.last.out &&
          !c.msgs.last.service &&
          !c.msgs.last.pinned) {
        c.msgs.removeLast();
      }
    }
    if (!host.humanOn &&
        c.msgs.isNotEmpty &&
        !c.msgs.last.out &&
        !c.msgs.last.service) {
      c.msgs.removeLast();
    }
    while (c.msgs.isNotEmpty && c.msgs.last.service) {
      c.msgs.removeLast();
    }
    _dirtyIdsFallback.add(c.id);
    c.touch();
    replyTo(c);
  }

  bool busy(Chat c) => runs.containsKey(c.id);

  void stop(Chat c) {
    _replyTimers.remove(c.id)?.cancel();
    cancelAskForChat(c.id);
    if (host.humanOn) {
      host.humanInterrupt(c);
      return;
    }
    host.closeWorkspaceSessions(c.id);
    runs[c.id]?.token.cancel();
  }

  void service(Chat c, String text) {
    c.msgs.add(Msg(
        id: nextId(),
        out: false,
        text: text,
        time: DateTime.now().millisecondsSinceEpoch,
        service: true));
    c.touch();
  }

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

  void publicAdvance(Chat c, int from, int to) => _advance(c, from, to);

  Future<List<ChatTurn>> historyFor(Chat chat) => _history(chat);

  Future<List<ChatTurn>> preparedHistory(Chat chat, String system,
          {AiCancel? cancel}) =>
      _preparedHistory(chat, system, cancel: cancel);

  Future<List<ChatTurn>?> compact(Chat chat, ChainNode? fallback,
          {AiCancel? cancel}) =>
      _compact(chat, fallback, cancel: cancel);

  Future<ToolResultPart> executeTool(Chat chat, ConversationRun run,
          ToolCallPart call, Map<String, HTool> tools) =>
      _executeTool(chat, run, call, tools);

  String _stickerMeaning(String id) => host.stickerMeaning(id);

  List<HistoryItem> _historyItems(Chat chat) => conversationHistoryItems(
        chat.msgs,
        stickerMeaning: _stickerMeaning,
        describeCompanion: host.humanOn
            ? (message) => host.humanDescribeFor(chat, message)
            : null,
      );

  Future<List<ChatTurn>> _history(Chat chat) {
    final config = host.ai;
    return buildConversationTurns(
      items: _historyItems(chat),
      messages: chat.msgs,
      checkpoint: config?.compactionOf(chat.id),
      capabilities: config == null
          ? const ModelCaps()
          : chainCaps(config.settings, chainFor(chat)),
      historyImages: config?.settings.historyImages ?? defaultHistoryImages,
      injectDepth: (turns) => _injectDepth(chat, turns),
      contextWindow: () {
        if (config == null) return null;
        final node = config.gateway
            .plan(nodes: chainFor(chat))
            .targets
            .firstOrNull
            ?.node;
        return node == null ? null : config.gateway.contextWindowFor(node);
      },
    );
  }

  List<ChainNode> chainFor(Chat chat) {
    final config = host.ai;
    if (config == null) return const [];
    return conversationChain(
      config.settings.chain,
      conversationId: chat.id,
      providerId: chat.persona.modelProvider,
      modelId: chat.persona.modelId,
      allowFallback: chat.persona.modelFallback,
    );
  }

  ConversationModel? modelFor(Chat chat, {bool trackServing = true}) {
    final config = host.ai;
    return config == null
        ? null
        : GatewayConversationModel(
            gateway: config.gateway,
            nodes: () => chainFor(chat),
            sessionId: chat.id,
            onServing: trackServing ? host.noteServing : null,
          );
  }

  String systemPrompt(Chat c) {
    final cfg = host.ai;
    final card = personas.personaFor(c);
    final base = buildSystemPrompt(
      PromptInput(
        personaName: c.persona.name,
        personaPrompt: c.persona.prompt,
        personaBio: c.persona.bio,
        personaExamples: c.persona.examples,
        userName: card.name,
        userBio: personas.userBio,
        userDescription:
            expandMacros(card.description, c.persona.name, card.name),
        userPosition: card.position,
        replyMode: cfg?.settings.replyMode ?? ReplyMode.full,
      ),
    );
    final world = _worldForReply(c);
    final head = world.staticTextFor(EntryPosition.beforeChar);
    final mid = world.staticTextFor(EntryPosition.afterChar);
    var prompt = [
      if (head.isNotEmpty) head,
      base,
      if (mid.isNotEmpty) mid,
    ].join('\n\n');
    if (host.humanToolsOn(c)) {
      final editable = worldEditableBlock(c);
      if (editable.isNotEmpty) prompt = '$prompt\n\n$editable';
    }
    final voice = host.speech;
    final genBlock = cfg == null || voice == null
        ? ''
        : genCapabilityBlock(genPrefsFor(c, cfg.settings, voice));
    final extra = [
      if (genBlock.isNotEmpty) genBlock,
    ];
    final tail = world.staticTextFor(EntryPosition.bottomNote);
    if (tail.isNotEmpty) extra.add(tail);
    if (extra.isEmpty) return prompt;
    return '$prompt\n\n${extra.join('\n\n')}';
  }

  WorldContext worldContextFor(Chat c, {List<String>? recentMessages}) {
    try {
      final books = worldBooks.resolve(c.persona.worldBookIds);
      if (books.isEmpty) return WorldContext();
      final messages = recentMessages ?? worldHistoryText(c);
      if (messages.isEmpty &&
          books.every((b) => b.entries.every((e) => !e.constant))) {
        return WorldContext();
      }
      return WorldInjector.evaluate(
        books,
        recentMessages: messages,
        rng: Random(WorldInjector.seedFor(
          c.id,
          c.msgs.where((message) => !message.service).length,
        )),
        budgetChars: worldBooks.budgetChars,
      ).context;
    } catch (_) {
      return WorldContext();
    }
  }

  /// One world evaluation per request. The system prefix, the depth turns and
  /// the dynamic user-tail all read this cached value, so a reply never rolls
  /// the world dice twice.
  WorldContext _worldForReply(Chat c) {
    final books = worldBooks.resolve(c.persona.worldBookIds);
    final real = [
      for (final message in c.msgs)
        if (!message.service) message,
    ];
    final last = real.isEmpty ? null : real.last;
    final revision = Object.hashAll([
      worldBooks.budgetK,
      for (final book in books)
        Object.hash(book.id, book.updatedAt, book.enabled, book.kind,
            book.entries.length),
      for (final entry in books.expand((book) => book.entries))
        Object.hash(entry.id, entry.enabled, entry.content, entry.constant,
            entry.position, entry.priority, entry.probability, entry.keys.join('\x1f')),
    ]);
    final key = '${c.id}|${real.length}|${last?.id}|'
        '${last?.text.hashCode}|${c.persona.worldBookIds?.join('\x1f')}|'
        '$revision';
    final cached = _worldCache;
    if (cached != null && _worldCacheKey == key) return cached;
    final world = worldContextFor(c);
    _worldCacheKey = key;
    _worldCache = world;
    return world;
  }

  /// Adds this turn's keyword-triggered lore to the newest user turn. The
  /// system prefix is deliberately untouched, so a dynamic hit cannot bust
  /// the provider's prompt cache.
  List<ChatTurn> _attachWorldTail(Chat chat, List<ChatTurn> turns) {
    final lore = _worldForReply(chat).dynamicTriggerText().trim();
    if (lore.isEmpty) return turns;
    final block = TextPart('\n\n[WORLD LORE — triggered this turn]\n$lore');
    for (var i = turns.length - 1; i >= 0; i--) {
      if (turns[i].role != 'user') continue;
      final out = List<ChatTurn>.of(turns);
      final last = out[i];
      out[i] = ChatTurn(last.role, [...last.content, block],
          sourceId: last.sourceId);
      return out;
    }
    return [...turns, ChatTurn('user', [block])];
  }

  String worldEditableBlock(Chat c) {
    try {
      final ids = c.persona.worldBookIds;
      if (ids == null || ids.isEmpty) return '';
      final rows = <String>[];
      for (final book in worldBooks.resolve(ids)) {
        for (final e in book.entries) {
          if (!e.aiEditable || !e.enabled || e.content.trim().isEmpty) continue;
          rows.add(
              '- ${e.id}: ${e.comment.trim().isEmpty ? book.name : e.comment.trim()}');
        }
      }
      if (rows.isEmpty) return '';
      return [
        '# Your own world book notes',
        'The user lets you refine these entries of the world book yourself, one small adjustment at a time, by calling memory with action "update_world". Keep each change in the spirit of what it already says.',
        rows.join('\n'),
      ].join('\n');
    } catch (_) {
      return '';
    }
  }

  List<String> worldHistoryText(Chat c, {int max = 40}) {
    final real =
        c.msgs.where((m) => !m.service && m.text.trim().isNotEmpty).toList();
    final start = real.length > max ? real.length - max : 0;
    return [for (var i = start; i < real.length; i++) real[i].text];
  }

  List<Skill> skillsFor(Chat c) {
    try {
      return skills.resolveFor(c.persona.skillIds);
    } catch (_) {
      return const [];
    }
  }

  bool _skillsOffered(Chat c) {
    if (!settings.skillsEnabled) return false;
    return skillsFor(c).isNotEmpty;
  }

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

  HTool? skillToolFor(Chat c) {
    if (!settings.skillsEnabled) return null;
    if (skillsFor(c).isEmpty) return null;
    return HTool(
      'read_skill',
      'Read an installed skill by its id and follow the returned instructions. Call it before doing a task that matches a skill description.',
      {
        'skill': {
          'type': 'string',
          'description':
              'Skill id as listed in <available_skills>, for example "pdf-tools".'
        },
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

  void _injectDepth(Chat c, List<ChatTurn> turns) {
    final card = personas.personaFor(c);
    if (card.position == PersonaPosition.atDepth) {
      injectPersonaDepth(
        turns,
        expandMacros(card.description, c.persona.name, card.name),
        depth: card.depth,
        role: card.role,
      );
    }
    try {
      for (final spec in _worldForReply(c).turns()) {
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
    } catch (_) {}
  }

  ConversationCompaction _compactionFor(Chat chat) => ConversationCompaction(
        chatId: chat.id,
        config: () => host.ai,
        nodes: () => chainFor(chat),
        systemPrompt: () => systemPrompt(chat),
        historyItems: () => _historyItems(chat),
        history: () => _history(chat),
      );

  Future<List<ChatTurn>> _preparedHistory(Chat chat, String system,
      {AiCancel? cancel}) async {
    final turns = await _compactionFor(chat).prepare(system, cancel: cancel);
    return _attachWorldTail(chat, turns);
  }

  Future<List<ChatTurn>?> _compact(Chat chat, ChainNode? fallback,
      {AiCancel? cancel}) async {
    final turns = await _compactionFor(chat).compact(fallback, cancel: cancel);
    return turns == null ? null : _attachWorldTail(chat, turns);
  }

  Future<CompactionReport> compactForTest(Chat chat) =>
      _compactionFor(chat).inspect();

  Future<void> replyTo(Chat chat) async {
    if (busy(chat)) return;
    if (host.humanOn) {
      await host.humanReply(chat);
      return;
    }
    final model = modelFor(chat);
    final unavailable = model == null
        ? L10n.current.aiSummaryNoNodes
        : model.unavailableReason();
    if (unavailable != null || model == null) {
      _advance(chat, St.sending, St.failed);
      service(chat, unavailable ?? L10n.current.aiSummaryNoNodes);
      return;
    }

    final run = ConversationRun();
    runs[chat.id] = run;
    chat.touch();
    _advance(chat, St.sending, St.sent);

    try {
      final prepared = await _preparePlainReply(chat, run);
      final sink = StreamReplySink(
        chat: chat,
        cancel: run.token,
        append: (text, {required streaming}) =>
            _appendReply(chat, text, streaming: streaming),
        advance: (from, to) => _advance(chat, from, to),
        notice: (text) => service(chat, text),
      );
      await runReplyPipeline(
        run: run,
        model: model,
        maxPass: settings.agentMaxPass,
        system: prepared.system,
        turns: prepared.turns,
        tools: prepared.tools,
        sink: sink,
        compact: (node) => _compact(chat, node, cancel: run.token),
        executeTool: (call, tool) => _executeTool(chat, run, call, tool),
        endReasoning: () async => traces.endThinking(chat),
        onReasoning: settings.showThinkingFor(chat)
            ? (delta) => traces.traceThinking(chat, delta)
            : null,
        pollSteering: () async {
          if (run.steeringQueue.isEmpty) return null;
          return run.steeringQueue.removeAt(0);
        },
      );
    } finally {
      for (final message in chat.msgs.where((message) => message.streaming)) {
        message.streaming = false;
        streams.drop(message.id);
      }
      _advance(chat, St.sending, St.sent);
      chat.typing = false;
      runs.remove(chat.id);
      host.closeWorkspaceSessions(chat.id);
      chat.touch();
      _dirtyIdsFallback.add(chat.id);
      save();
    }
  }

  /// Humanized chats collect rapid-fire messages before asking the model once.
  /// The user's bubbles are already on screen and on disk; only the request
  /// waits. A zero setting keeps the old immediate behavior.
  void _replyAfterInbound(Chat chat) {
    _replyTimers.remove(chat.id)?.cancel();
    final wait = host.humanOn ? host.humanInboundDebounceMs : 0;
    if (wait <= 0) {
      unawaited(replyTo(chat));
      return;
    }
    _replyTimers[chat.id] = Timer(Duration(milliseconds: wait), () {
      _replyTimers.remove(chat.id);
      unawaited(replyTo(chat));
    });
  }

  Future<PreparedReply> _preparePlainReply(
      Chat chat, ConversationRun run) async {
    Future<Msg?> sendGenerated(String text,
            {MsgKind kind = MsgKind.text, Map<String, dynamic>? data}) async =>
        _appendReply(chat, text, streaming: false, kind: kind, data: data);
    final caps = await host.capabilitiesFor(chat, run, send: sendGenerated);
    final base = systemPrompt(chat);
    final system =
        caps.staticPrompt.isEmpty ? base : '$base\n\n${caps.staticPrompt}';
    final turns = await _preparedHistory(chat, system, cancel: run.token);
    return (system: system, turns: turns, tools: caps.tools);
  }

  Future<ToolResultPart> _executeTool(Chat chat, ConversationRun run,
      ToolCallPart call, Map<String, HTool> tools) async {
    final show = settings.showToolCallsFor(chat);
    final server = show ? host.mcpServerFor(chat, call) : '';
    final row = show ? traces.traceTool(chat, call, mcp: server) : null;
    run.toolRow = row;
    try {
      final result = await host.invokeTool(call, tools);
      final text = result.result;
      host.logTool(
          '${chat.persona.name}: ${call.name}(${jsonEncode(call.args)}) -> ${text.length > 160 ? '${text.substring(0, 160)}…' : text}');
      if (row != null) {
        traces.endTool(chat, row, result: text, isError: result.isError);
      }
      return result;
    } finally {
      run.toolRow = null;
    }
  }

  Msg _appendReply(Chat chat, String text,
      {required bool streaming,
      MsgKind kind = MsgKind.text,
      Map<String, dynamic>? data}) {
    final message = Msg(
        id: nextId(),
        out: false,
        text: text,
        time: nowMs,
        kind: kind,
        data: data,
        streaming: streaming);
    if (settings.haptics) {
      try {
        HapticFeedback.lightImpact();
      } catch (_) {}
    }
    chat.msgs.add(message);
    watch(message, chat, chat.msgs.length - 1);
    if (settings.openId != chat.id) chat.unread++;
    return message;
  }
}

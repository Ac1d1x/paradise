import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/perf.dart';
import '../models.dart';
import '../persona/persona_store.dart';
import '../settings/store_settings.dart';
import '../skills/skill_store.dart';
import '../world_book/world_store.dart';
import 'chat_host.dart';
import 'chat_persistence.dart';
import 'conversation_context.dart';
import 'reply_run.dart';
import 'reply_runner.dart';
import 'trace_store.dart';

/// Thin chat transcript facade composing [ChatPersistence],
/// [ConversationContext], and [ReplyRunner].
class ChatController {
  ChatController({
    required SharedPreferences prefs,
    required PersonaStore personas,
    required this.settings,
    required this.traces,
    required SkillStore skills,
    required WorldStore worldBooks,
    required this.host,
    required this.nextId,
  })  : _prefs = prefs,
        context = ConversationContext(
          personas: personas,
          settings: settings,
          skills: skills,
          worldBooks: worldBooks,
          host: host,
        );

  final SharedPreferences _prefs;
  final StoreSettings settings;
  final TraceStore traces;
  final ChatRuntimeHost host;
  final String Function() nextId;

  final List<Chat> chats = [];

  late final ChatPersistence persistence = ChatPersistence(
    prefs: _prefs,
    host: host,
    chats: () => chats,
  );
  final ConversationContext context;
  late final ReplyRunner runner = ReplyRunner(
    settings: settings,
    traces: traces,
    host: host,
    context: context,
    persistence: persistence,
    chats: () => chats,
    nextId: nextId,
  );

  // --------------------------------------------------- delegated state/views

  Map<String, ConversationRun> get runs => runner.runs;
  StreamBus get streams => persistence.streams;
  bool get loadReliable => persistence.loadReliable;
  int get maxOrd => persistence.maxOrd;
  void scheduleSave() => persistence.scheduleSave();

  Future<void> loadChats({String? dbPath}) =>
      persistence.load(chats, dbPath: dbPath);

  Future<void> flush() => persistence.flush();

  Future<void> shutdownForReplace() async {
    runner.cancelTimers();
    await persistence.shutdown();
  }

  void listenChat(Chat c) => persistence.attach(c);
  void unlistenChat(Chat c) => persistence.detach(c);
  void chatsChanged() => persistence.markAllDirty();

  void saveChat(Chat c) {
    c.touch();
    persistence.scheduleSave();
  }

  void setChatWallpaper(Chat c, String? path) {
    c.wallpaperPath = path;
    c.touch();
    persistence.saveNow();
    host.bump();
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

  List<(Chat, Msg)> searchAll(
    String q, {
    Chat? only,
    bool Function(Msg)? where,
  }) {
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

  // --------------------------------------------------------------- chat CRUD

  Chat addChat(Persona persona) {
    final c = Chat(id: nextId(), persona: persona);
    final greetingText = persona.greeting.trim();
    if (greetingText.isNotEmpty) {
      persistence.appendMsg(c, Msg(
        id: nextId(),
        out: false,
        text: greetingText,
        time: DateTime.now().millisecondsSinceEpoch,
      ));
    }
    persistence.attach(c);
    chats.add(c);
    persistence.markDirty(c);
    host.bump();
    persistence.scheduleSave();
    return c;
  }

  void updatePersona(Chat c, void Function(Persona p) patch) {
    final prevFreq = c.persona.proactiveFreq;
    patch(c.persona);
    if (c.persona.proactiveFreq != prevFreq) c.human.nextCheckinAt = 0;
    c.touch();
  }

  void deleteChat(Chat c) {
    runner.stop(c);
    persistence.detach(c);
    chats.remove(c);
    host.ai?.setCompaction(c.id, null);
    persistence.markDeleted(c.id);
    host.bump();
    persistence.scheduleSave();
  }

  void clearHistory(Chat c) {
    runner.stop(c);
    c.msgs.clear();
    c.unread = 0;
    c.markedUnread = false;
    host.ai?.setCompaction(c.id, null);
    persistence.markDirty(c, fullRewrite: true);
    c.touch();
  }

  void deleteMsg(Chat c, Msg m) {
    c.msgs.remove(m);
    persistence.markDirty(c, fullRewrite: true);
    persistence.reindex(c);
    c.touch();
  }

  void editMsg(Chat c, Msg m, String text) {
    final t = text.trim();
    if (t.isEmpty || t == m.text || m.recalled) return;
    m.edits.add(m.text);
    m.text = t;
    m.edited = true;
    final at = c.msgs.indexOf(m);
    if (!m.out && host.humanOn) {
      final parts = host.splitEditedAssistantText(t);
      if (parts.length > 1) {
        m.text = parts.first;
        for (var i = 1; i < parts.length; i++) {
          c.msgs.insert(
            at + i,
            Msg(
              id: nextId(),
              out: false,
              text: parts[i],
              time: m.time + i,
              edited: true,
              edits: [m.edits.last],
            ),
          );
        }
        persistence.markDirty(c, fullRewrite: true);
        persistence.reindex(c);
      } else if (at >= 0) {
        persistence.markMsgDirty(c, at);
      }
    } else if (at >= 0) {
      persistence.markMsgDirty(c, at);
    }
    c.touch();
    persistence.saveNow();
  }

  void pinMsg(Chat c, Msg m, [bool? on]) {
    m.pinned = on ?? !m.pinned;
    persistence.markMsg(c, m);
    c.touch();
    persistence.saveNow();
  }

  void acceptTransfer(Chat c, Msg m, {bool accept = true}) {
    m.data['status'] = accept ? 'accepted' : 'declined';
    persistence.markMsg(c, m);
    c.touch();
    persistence.saveNow();
  }

  void canvasRenderFailed(Chat c, Msg m, String error) {
    final trimmed = error.length > 160 ? error.substring(0, 160) : error;
    if ('${m.data['renderError'] ?? ''}' == trimmed) return;
    m.data['renderError'] = trimmed;
    persistence.markMsg(c, m);
    c.touch();
    if (kDebugMode) {
      debugPrint('ParaStore: canvasRenderFailed [${m.kind.name}] $trimmed');
    }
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
      clearHistory(c);
    }
  }

  // ------------------------------------------------ outbound, polls & replies

  Msg addOut(
    Chat c, {
    String text = '',
    MsgKind kind = MsgKind.text,
    Map<String, dynamic>? data,
    String? reply,
  }) {
    final m = Msg(
      id: nextId(),
      out: true,
      text: text.trim(),
      time: DateTime.now().millisecondsSinceEpoch,
      reply: reply,
      state: St.sending,
      kind: kind,
      data: data,
    );
    persistence.appendMsg(c, m);
    c.draft = '';
    c.touch();
    return m;
  }

  void send(
    Chat c,
    String text, {
    String? reply,
    MsgKind kind = MsgKind.text,
    Map<String, dynamic>? data,
  }) {
    final t = text.trim();
    if (t.isEmpty && kind == MsgKind.text) return;
    sendBatch(c, [(kind: kind, data: data ?? const {}, text: t)], reply: reply);
  }

  void sendBatch(
    Chat c,
    List<({MsgKind kind, Map<String, dynamic> data, String text})> items, {
    String? reply,
  }) {
    if (items.isEmpty) return;
    final active = runs[c.id];
    final steering = active != null && active.steerable &&
        items.every((item) => item.kind == MsgKind.text && item.text.trim().isNotEmpty);
    if (!steering && active != null) runner.interruptRun(c);
    host.humanOnUser(c);
    if (steering) {
      final joiner = items
          .map((e) => e.text.trim())
          .where((e) => e.isNotEmpty)
          .join(' ');
      if (joiner.isNotEmpty) active.steer(joiner);
    }
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      addOut(
        c,
        text: it.text,
        kind: it.kind,
        data: it.data.isEmpty ? null : it.data,
        reply: i == 0 ? reply : null,
      );
    }
    if (!steering) runner.replyAfterInbound(c);
  }

  void retry(Chat c, Msg m) {
    if (m.state != St.failed) return;
    m.state = St.sending;
    persistence.markMsg(c, m);
    c.touch();
    runner.replyTo(c);
  }

  void regenerate(Chat c) {
    cancelAskForChat(c.id);
    if (host.humanOn) {
      runner.interruptRun(c);
      while (c.msgs.isNotEmpty &&
          !c.msgs.last.out &&
          !c.msgs.last.service &&
          !c.msgs.last.pinned) {
        c.msgs.removeLast();
      }
    } else if (c.msgs.isNotEmpty &&
        !c.msgs.last.out &&
        !c.msgs.last.service) {
      c.msgs.removeLast();
    }
    while (c.msgs.isNotEmpty && c.msgs.last.service) {
      c.msgs.removeLast();
    }
    persistence.markDirty(c, fullRewrite: true);
    c.touch();
    runner.replyTo(c);
  }

  void _touchIf(Chat c, Msg m, bool mutated) {
    if (!mutated) return;
    persistence.markMsg(c, m);
    c.touch();
  }

  void votePoll(Chat c, Msg m, int idx) =>
      _touchIf(c, m, traces.votePoll(m, idx));

  void setAskCustom(Chat c, Msg m, String text) =>
      _touchIf(c, m, traces.setAskCustom(m, text));

  bool submitAskPoll(Chat c, Msg m) {
    final ok = traces.submitAskPoll(m);
    _touchIf(c, m, ok);
    return ok;
  }

  void skipAskPoll(Chat c, Msg m) => _touchIf(c, m, traces.skipAskPoll(m));

  void cancelAskForChat(String chatId) => traces.cancelForChat(chats, chatId);
}

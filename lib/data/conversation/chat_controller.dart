import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/perf.dart';
import '../ai/prompt.dart';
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
    required this.personas,
    required this.settings,
    required this.traces,
    required SkillStore skills,
    required WorldStore worldBooks,
    required this.host,
    required this.nextId,
    required this.isHeadless,
  }) : _prefs = prefs {
    context = ConversationContext(
      personas: personas,
      settings: settings,
      skills: skills,
      worldBooks: worldBooks,
      host: host,
      persistence: persistence,
      isHeadless: isHeadless,
    );
  }

  final SharedPreferences _prefs;
  final PersonaStore personas;
  final StoreSettings settings;
  final TraceStore traces;
  final ChatRuntimeHost host;
  final String Function() nextId;
  final bool Function() isHeadless;

  final List<Chat> chats = [];

  late final ChatPersistence persistence = ChatPersistence(
    prefs: _prefs,
    host: host,
    chats: () => chats,
  );
  late final ConversationContext context;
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

  Future<void> loadChats({String? dbPath}) async {
    await persistence.load(chats, dbPath: dbPath);
    persistence.recall?.readSettings = () => settings.recall;
  }

  Future<void> flush() => persistence.flush();

  Future<void> shutdownForReplace() async {
    runner.cancelTimers();
    await context.stagedCompactions.shutdown();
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

  int get attachBytes => chats.fold(0, (sum, c) => sum + persistence.statistics.stats(c).bytes);
  int get outgoingCount => chats.fold(0, (sum, c) => sum + persistence.statistics.stats(c).outgoing);

  void clearMedia() {
    for (final c in chats) {
      persistence.replaceMessages(
          c,
          c.msgs.where((m) => !(m.kind == MsgKind.photo ||
              m.kind == MsgKind.video ||
              m.kind == MsgKind.file ||
              m.kind == MsgKind.music)));
      c.touch();
    }
  }

  List<(Chat, Msg)> searchAll(
    String q, {
    Chat? only,
    bool Function(Msg)? where,
    int? limit,
  }) {
    final t = q.trim().toLowerCase();
    final out = <(Chat, Msg)>[];
    for (final c in only == null ? chats : [only]) {
      for (final m in c.msgs) {
        if (m.service) continue;
        if (where != null && !where(m)) continue;
        if (t.isNotEmpty && !m.haystack.contains(t)) continue;
        out.add((c, m));
        if (limit != null && limit > 0 && out.length >= limit * 2) {
          out.sort((a, b) => b.$2.time.compareTo(a.$2.time));
          out.length = limit;
        }
      }
    }
    out.sort((a, b) => b.$2.time.compareTo(a.$2.time));
    if (limit != null && limit >= 0 && out.length > limit) out.length = limit;
    return out;
  }

  // --------------------------------------------------------------- chat CRUD

  Chat addChat(Persona persona) {
    final c = Chat(id: nextId(), persona: persona);
    final greetingText = expandMacros(
      persona.greeting,
      persona.name,
      personas.activePersona.name,
    ).trim();
    if (greetingText.isNotEmpty) {
      persistence.appendMsg(
          c,
          Msg(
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
    context.invalidateStaged(c.id);
    runner.stop(c);
    host.closeWorkspaceSessions(c.id);
    c.resetInteraction();
    persistence.detach(c);
    chats.remove(c);
    persistence.markDeleted(c.id);
    host.bump();
    persistence.scheduleSave();
  }

  void clearHistory(Chat c) {
    context.invalidateStaged(c.id);
    runner.stop(c);
    c.resetInteraction();
    persistence.resetHistory(c);
    c.unread = 0;
    c.markedUnread = false;
    c.touch();
  }

  void deleteMsg(Chat c, Msg m) {
    context.invalidateStaged(c.id);
    persistence.replaceMessages(c, c.msgs.where((item) => item != m));
    c.touch();
  }

  void editMsg(Chat c, Msg m, String text) {
    final t = text.trim();
    if (t.isEmpty || t == m.text || m.recalled) return;
    context.invalidateStaged(c.id);
    m.edits.add(m.text);
    m.text = t;
    m.edited = true;
    if (m.out) m.data.remove('recallSnapshot');
    if (!m.out && host.humanOn) {
      final parts = host.splitEditedAssistantText(t);
      if (parts.length > 1) {
        final at = c.msgs.indexOf(m);
        if (at < 0) return;
        final revised = [...c.msgs];
        m.text = parts.first;
        for (var i = 1; i < parts.length; i++) {
          revised.insert(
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
        persistence.replaceMessages(c, revised);
      }
    }
    c.touch();
    persistence.saveNow();
  }

  void pinMsg(Chat c, Msg m, [bool? on]) {
    m.pinned = on ?? !m.pinned;
    c.touch();
    persistence.saveNow();
  }

  void acceptTransfer(Chat c, Msg m, {bool accept = true}) {
    m.data['status'] = accept ? 'accepted' : 'declined';
    c.touch();
    persistence.saveNow();
  }

  void canvasRenderFailed(Chat c, Msg m, String error) {
    final trimmed = error.length > 160 ? error.substring(0, 160) : error;
    if ('${m.data['renderError'] ?? ''}' == trimmed) return;
    m.data['renderError'] = trimmed;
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
    final steering = active != null &&
        active.steerable &&
        items.every(
            (item) => item.kind == MsgKind.text && item.text.trim().isNotEmpty);
    if (!steering && active != null) runner.interruptRun(c);
    host.humanOnUser(c);
    if (steering) {
      final joiner =
          items.map((e) => e.text.trim()).where((e) => e.isNotEmpty).join(' ');
      if (joiner.isNotEmpty) active.steer(joiner);
    }
    var anchorId = '';
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final added = addOut(
        c,
        text: it.text,
        kind: it.kind,
        data: it.data.isEmpty ? null : it.data,
        reply: i == 0 ? reply : null,
      );
      anchorId = added.id;
    }
    if (!steering) runner.replyAfterInbound(c, anchorId);
  }

  void retry(Chat c, Msg m) {
    if (m.state != St.failed) return;
    m.state = St.sending;
    c.touch();
    runner.replyTo(c, recallAnchorId: m.out && !m.service ? m.id : null);
  }

  void regenerate(Chat c) {
    cancelAskForChat(c.id);
    final history = [...c.msgs];
    if (host.humanOn) {
      runner.interruptRun(c);
      while (history.isNotEmpty &&
          !history.last.out &&
          !history.last.service &&
          !history.last.pinned) {
        history.removeLast();
      }
    } else if (history.isNotEmpty &&
        !history.last.out &&
        !history.last.service) {
      history.removeLast();
    }
    while (history.isNotEmpty && history.last.service) {
      history.removeLast();
    }
    persistence.replaceMessages(c, history);
    c.touch();
    final anchorId =
        c.msgs.where((item) => item.out && !item.service).lastOrNull?.id;
    runner.replyTo(c, recallAnchorId: anchorId);
  }

  void _touchIf(Chat c, bool mutated) {
    if (!mutated) return;
    c.touch();
  }

  void votePoll(Chat c, Msg m, int idx) => _touchIf(c, traces.votePoll(m, idx));

  void setAskCustom(Chat c, Msg m, String text) =>
      _touchIf(c, traces.setAskCustom(m, text));

  bool submitAskPoll(Chat c, Msg m) {
    final ok = traces.submitAskPoll(m);
    _touchIf(c, ok);
    return ok;
  }

  void skipAskPoll(Chat c, Msg m) => _touchIf(c, traces.skipAskPoll(m));

  void cancelAskForChat(String chatId) => traces.cancelForChat(chats, chatId);
}

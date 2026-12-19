import '../models.dart';
import 'chat_controller.dart';

extension ChatListOperations on ChatController {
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

  int get attachBytes =>
      chats.fold(0, (sum, c) => sum + persistence.statistics.stats(c).bytes);
  int get outgoingCount =>
      chats.fold(0, (sum, c) => sum + persistence.statistics.stats(c).outgoing);

  void clearMedia() {
    for (final c in chats) {
      if (!runner.accepts(c)) continue;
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
}

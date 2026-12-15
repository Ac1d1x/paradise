import '../../ai/content.dart' show TextPart;
import '../../ai/conversation_model.dart' show ChatTurn;
import '../../models.dart';
import '../hub.dart';
import 'human_pacing.dart';
import 'proactive_queue.dart';

/// Formats a compact one-line current clock string shared by both plain and
/// humanized modes (eliminating the need for a `get_time` tool round-trip).
String formatCurrentClock(int nowMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(nowMs);
  final off = d.timeZoneOffset;
  final sign = off.isNegative ? '-' : '+';
  final tz =
      'UTC$sign${off.inHours.abs().toString().padLeft(2, '0')}:${(off.inMinutes.abs() % 60).toString().padLeft(2, '0')}';
  final weekday = const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
      [d.weekday - 1];
  return '${d.toIso8601String().substring(0, 16).replaceFirst('T', ' ')} ($weekday, $tz)';
}

/// Attaches a tiny ephemeral current-time note to the newest user turn in plain
/// mode without mutating the cached system prompt.
List<ChatTurn> attachPlainClock(List<ChatTurn> turns, int nowMs) {
  final block = TextPart(
    '\n\n[Current time: ${formatCurrentClock(nowMs)}]',
    ephemeral: true,
  );
  if (turns.isNotEmpty && turns.last.role == 'user') {
    final out = List<ChatTurn>.of(turns);
    final last = out.last;
    out[out.length - 1] = ChatTurn(
      last.role,
      [...last.content, block],
      sourceId: last.sourceId,
    );
    return out;
  }
  return [...turns, ChatTurn('user', [block])];
}

/// Turn-local dynamic context attached to the newest user turn so the system
/// prefix remains byte-identical across turns for prompt caching.
class HumanLiveContext {
  HumanLiveContext({required this.hub, required this.nowMs});

  final HumanHub hub;
  final int Function() nowMs;

  String timeBlock(Chat c) {
    final st = c.human;
    final now = nowMs();
    final hs = hub.settings;
    final userGap =
        st.lastUserAt == 0 ? 'never' : '${humanAgo(now - st.lastUserAt)} ago';
    final aiGap =
        st.lastAiAt == 0 ? 'never' : '${humanAgo(now - st.lastAiAt)} ago';
    return [
      'Current time: ${formatCurrentClock(now)}.',
      'Last message from user: ${st.lastUserAt == 0 ? 'none' : hm(st.lastUserAt)} ($userGap). Last from you: ${st.lastAiAt == 0 ? 'none' : hm(st.lastAiAt)} ($aiGap).',
      'Quiet hours: ${hs.quiet ? '${_clock(hs.quietStart)}-${_clock(hs.quietEnd)}' : 'off'}${hs.inQuietHours(now) ? ' (quiet hours NOW)' : ''}. Do-not-disturb: ${hs.dnd ? 'ON' : 'off'}.',
    ].join('\n');
  }

  static String _clock(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  String build(
    Chat c, {
    ScheduledTask? task,
    required bool remindEnabled,
    required bool hasAnyTools,
  }) {
    final hs = hub.settings;
    final now = nowMs();
    final b = <String>[
      '# Live context\n${timeBlock(c)}',
    ];

    final open = hub.scheduler.open(chatId: c.id);
    if (open.isNotEmpty && remindEnabled) {
      b.add(
        '# Pending reminders\n${open.map((t) => '- ${t.id} at ${DateTime.fromMillisecondsSinceEpoch(t.fireAt).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} (in ${humanAgo(t.fireAt - now)}): "${t.prompt}"').join('\n')}',
      );
    }

    final note = hub.interruptNotes.remove(c.id);
    if (note != null && note.isNotEmpty) {
      b.add(
        '# Interrupted draft\nThe user wrote again while you were typing. These unsent parts were dropped: "$note". Respond naturally to their new message.',
      );
    }

    if (task != null) {
      b.add([
        '# Proactive wake',
        'Nobody just wrote to you. ${templateFor(task.type)}',
        'Note left earlier: "${task.prompt}".',
        'If it makes no sense to disturb the user right now, reply with an empty message.${hasAnyTools ? ' You may use tools.' : ''}',
        if (remindEnabled)
          'Proactive limit: ${c.human.consecutiveProactive}/${hs.maxConsecutive} in a row.',
      ].join('\n'));
    }

    return b.join('\n\n');
  }

  /// Attaches the live block to the last user turn, or to the proactive event
  /// when present, without ever mutating the cached system prompt.
  List<ChatTurn> attachLive(
      List<ChatTurn> turns, String live, ChatTurn? event) {
    final block = TextPart('\n\n[LIVE CONTEXT — refreshed this turn]\n$live',
        ephemeral: true);
    if (event != null) {
      return [
        ...turns,
        ChatTurn('user', [...event.content, block], sourceId: event.sourceId),
      ];
    }
    if (turns.isNotEmpty && turns.last.role == 'user') {
      final out = List<ChatTurn>.of(turns);
      final last = out.last;
      out[out.length - 1] = ChatTurn(
        last.role,
        [...last.content, block],
        sourceId: last.sourceId,
      );
      return out;
    }
    return [...turns, ChatTurn('user', [block])];
  }
}

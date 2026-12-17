import '../../ai/content.dart' show TextPart;
import '../../ai/conversation_model.dart' show ChatTurn;
import '../../models.dart';
import '../hub.dart';
import 'proactive_queue.dart';

/// Formats a compact one-line current clock string shared by both plain and
/// humanized modes (eliminating the need for a `get_time` tool round-trip).
String formatCurrentClock(int nowMs, {bool compact = false}) {
  final d = DateTime.fromMillisecondsSinceEpoch(nowMs);
  final date = d.toIso8601String().substring(0, 16).replaceFirst('T', ' ');
  final weekday =
      const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d.weekday - 1];
  if (compact) return '$date $weekday';
  final off = d.timeZoneOffset;
  final sign = off.isNegative ? '-' : '+';
  final tz = 'UTC$sign${_clock(off.inMinutes.abs())}';
  return '$date ($weekday, $tz)';
}

String _clock(int m) =>
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// Attaches a tiny ephemeral current-time note to the newest user turn in plain
/// mode without mutating the cached system prompt.
List<ChatTurn> attachPlainClock(List<ChatTurn> turns, int nowMs) {
  return _attachTail(turns, '[Current time: ${formatCurrentClock(nowMs)}]');
}

List<ChatTurn> _attachTail(List<ChatTurn> turns, String text) {
  final block = TextPart('\n\n$text', ephemeral: true);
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
  return [
    ...turns,
    ChatTurn('user', [block])
  ];
}

/// Turn-local dynamic context attached to the newest user turn so the system
/// prefix remains byte-identical across turns for prompt caching.
class HumanLiveContext {
  HumanLiveContext({required this.hub, required this.nowMs});

  final HumanHub hub;
  final int Function() nowMs;

  String build(
    Chat c, {
    ScheduledTask? task,
    required bool remindEnabled,
    required bool hasAnyTools,
  }) {
    final now = nowMs();
    final hs = hub.settings;
    final gap = now - c.human.lastAiAt;
    final quiet = hs.inQuietHours(now);
    final time = [
      'Now: ${formatCurrentClock(now, compact: true)}',
      if (c.human.lastAiAt > 0 &&
          gap >= const Duration(minutes: 15).inMilliseconds)
        'gap: ${gap ~/ 60000}m',
      if (quiet || task != null)
        'Quiet: ${hs.quiet ? '${_clock(hs.quietStart)}-${_clock(hs.quietEnd)}' : 'off'}${quiet ? ' (now)' : ''}',
    ];
    final b = ['[${time.join(' | ')}]'];
    if (remindEnabled) {
      for (final reminder in hub.scheduler.open(chatId: c.id)) {
        final due = formatCurrentClock(reminder.fireAt, compact: true);
        b.add('[Reminder ${reminder.id} $due] ${reminder.prompt}');
      }
    }
    final note = hub.interruptNotes.remove(c.id);
    if (note != null && note.isNotEmpty) {
      b.add('[Interrupted draft, unsent] $note');
    }
    if (task != null) {
      b.add(
          '[Proactive wake] Nobody just wrote to you. ${templateFor(task.type)}'
          '${task.prompt.isEmpty ? '' : ' Context: "${task.prompt}".'}'
          '${hasAnyTools ? ' Tools are available if needed.' : ''}');
      if (task.type == ProactiveType.checkin) {
        b.add(
            'Consecutive check-ins: ${c.human.consecutiveProactive}/${hs.maxConsecutive}');
      }
    }
    return b.join('\n');
  }

  /// Attaches the live block to the last user turn, or to the proactive event
  /// when present, without ever mutating the cached system prompt.
  List<ChatTurn> attachLive(
      List<ChatTurn> turns, String live, ChatTurn? event) {
    if (event == null) return _attachTail(turns, live);
    return [
      ...turns,
      ChatTurn(
          'user', [...event.content, TextPart('\n\n$live', ephemeral: true)],
          sourceId: event.sourceId),
    ];
  }
}

import '../../conversation/reply_tool.dart';
import '../../models.dart';
import '../engine/human_pacing.dart' show humanAgo;
import '../engine/proactive_queue.dart';
import '../hub.dart';

/// Parses a human-readable time string into an epoch millisecond timestamp.
///
/// Accepts:
/// - ISO/local datetime: `2026-12-16 08:30`, `2026-12-16T08:30`, `2026-12-16 08:30:00`
/// - Clock-only time: `08:30` or `22:15` (today if still in the future, else tomorrow)
int? parseRemindAt(String raw, int nowMs) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  final clockOnly = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(text);
  if (clockOnly != null) {
    final h = int.parse(clockOnly.group(1)!);
    final m = int.parse(clockOnly.group(2)!);
    final s = int.tryParse(clockOnly.group(3) ?? '0') ?? 0;
    if (h < 0 || h > 23 || m < 0 || m > 59 || s < 0 || s > 59) return null;
    final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
    var target = DateTime(now.year, now.month, now.day, h, m, s);
    if (!target.isAfter(now)) {
      target = target.add(const Duration(days: 1));
    }
    return target.millisecondsSinceEpoch;
  }

  final iso = DateTime.tryParse(text.replaceFirst(' ', 'T'));
  if (iso != null) return iso.millisecondsSinceEpoch;
  return null;
}

/// Modern single-responsibility `remind` tool replacing the legacy millisecond
/// `schedule` tool. Mounted only when proactive messaging is enabled.
List<HTool> companionRemindTools({
  required Chat chat,
  required HumanHub hub,
  required int Function() nowMs,
}) {
  if (!hub.settings.proactive) return const [];
  return [
    HTool(
      'remind',
      'Schedule or cancel a future reminder or check-in message for this chat. '
          'Use action set with either at (local time like "2026-12-16 08:30" or '
          '"08:30") or in_minutes (integer minutes from now) plus note. '
          'Use action cancel with id to call off a pending reminder.',
      {
        'action': {
          'type': 'string',
          'description': 'set or cancel.',
          'enum': const ['set', 'cancel'],
        },
        'at': {
          'type': 'string',
          'description':
              'Local target time, e.g. "2026-12-16 08:30" or "21:00".',
        },
        'in_minutes': {
          'type': 'integer',
          'description': 'Minutes from now (e.g. 30, 120), alternative to at.',
        },
        'note': {
          'type': 'string',
          'description': 'What to remind the user about or follow up on.',
        },
        'urgent': {
          'type': 'boolean',
          'description':
              'Set true only for time-critical reminders that may pass quiet hours.',
        },
        'id': {
          'type': 'string',
          'description': 'Pending reminder id, for action cancel.',
        },
      },
      (args) async {
        final action = '${args['action'] ?? 'set'}'.trim().toLowerCase();
        final now = nowMs();
        if (action == 'cancel') {
          final id = '${args['id'] ?? ''}'.trim();
          if (id.isEmpty) return 'Error: id is required to cancel.';
          final ok = hub.scheduler.byId(id)?.chatId == chat.id && hub.scheduler.cancel(id);
          if (ok) {
            hub.changed(tasks: true);
            await hub.flush();
          }
          return ok ? 'Cancelled $id.' : 'No pending reminder with id $id.';
        }
        if (action != 'set') {
          return 'Error: action must be set or cancel.';
        }
        final note = '${args['note'] ?? ''}'.trim();
        if (note.isEmpty) return 'Error: note is required.';

        int? delayMs;
        final atRaw = '${args['at'] ?? ''}'.trim();
        if (atRaw.isNotEmpty) {
          final targetMs = parseRemindAt(atRaw, now);
          if (targetMs == null) {
            return 'Error: invalid time "$atRaw". Use "YYYY-MM-DD HH:MM" or "HH:MM".';
          }
          delayMs = (targetMs - now).clamp(0, 30 * 86400000);
        } else if (args['in_minutes'] is num) {
          final mins = (args['in_minutes'] as num).round();
          if (mins <= 0) return 'Error: in_minutes must be greater than 0.';
          delayMs = (mins * 60000).clamp(60000, 30 * 86400000);
        } else {
          return 'Error: provide either at or in_minutes.';
        }

        final task = hub.scheduler.schedule(
          chatId: chat.id,
          delayMs: delayMs,
          prompt: note,
          type: ProactiveType.reminder,
          urgent: args['urgent'] == true,
          now: now,
        );
        hub.changed(tasks: true);
        await hub.flush();
        final fireLocal = DateTime.fromMillisecondsSinceEpoch(task.fireAt)
            .toIso8601String()
            .substring(0, 16)
            .replaceFirst('T', ' ');
        final quietNote = hub.settings.inQuietHours(task.fireAt) && !task.urgent
            ? ' (inside quiet hours; will defer until morning)'
            : '';
        return 'Reminder ${task.id} set for $fireLocal (in ${humanAgo(delayMs)})$quietNote.';
      },
      required: const ['action'],
    ),
  ];
}

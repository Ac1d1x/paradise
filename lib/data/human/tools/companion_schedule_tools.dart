import 'dart:math' show max;
import '../../conversation/reply_tool.dart';
import '../../models.dart';
import '../human_models.dart';
import '../scheduler.dart';
import 'companion_tool_context.dart';

/// Time, presence, life schedule and scheduled-message tools.
List<HTool> companionScheduleTools(CompanionToolContext ctx) {
  final c = ctx.chat;
  final hh = ctx.hub;
  final hs = ctx.settings;
  final st = ctx.state;

  return [
    HTool(
      'get_time',
      'Current time, time zone, and how long ago the user and you last wrote. Call it before scheduling something if unsure.',
      {},
      (a) async => ctx.timeBlock(c, ctx.nowMs),
    ),
    HTool(
      'schedule_message',
      'Make yourself write to the user later. You will be woken at that time with your prompt and may use tools then. type is one of greeting, check_in, reminder, share, apology, continue, break_ice, after_schedule, custom, the system then uses the matching template.',
      {
        'time_ms': p('integer', 'Delay from now in milliseconds, e.g. 1800000 for 30 minutes.'),
        'prompt': p('string', 'Instruction for your future self.'),
        'condition': p('string', 'always, user_silent (only if the user has not written by then), user_active, ai_free. Default always.'),
        'type': p('string', 'Kind of message.', values: ['greeting', 'check_in', 'reminder', 'share', 'apology', 'continue', 'break_ice', 'after_schedule', 'custom']),
        'urgent': p('boolean', 'Only for time critical things, may pass quiet hours when the user allows it.'),
      },
      (a) async {
        final delay = intArg(a, 'time_ms', 600000);
        final t = hh.scheduler.schedule(
          chatId: c.id,
          delayMs: delay,
          prompt: strArg(a, 'prompt'),
          condition: strArg(a, 'condition', 'always'),
          type: proactiveTypeOf(strArg(a, 'type', 'custom')),
          urgent: a['urgent'] == true,
        );
        final warn = hs.inQuietHours(t.fireAt) && !(t.urgent && hs.allowUrgent)
            ? ' Note: that moment is inside the user quiet hours, it will be deferred to the morning.'
            : '';
        hh.changed();
        return 'Scheduled ${t.id} for ${DateTime.fromMillisecondsSinceEpoch(t.fireAt).toIso8601String().substring(0, 16)} (in ${ago(delay)}).$warn\n${ctx.timeBlock(c, ctx.nowMs)}';
      },
      required: ['time_ms', 'prompt'],
    ),
    HTool(
      'cancel_scheduled',
      'Cancel a scheduled message that has not fired.',
      {'id': p('string', 'Task id')},
      (a) async {
        final ok = hh.scheduler.cancel(strArg(a, 'id'));
        hh.changed();
        return ok ? 'Cancelled.' : 'No open task with that id.';
      },
      required: ['id'],
    ),
    HTool(
      'modify_scheduled',
      'Change time and or prompt of a scheduled message. Also keeps a parked task alive after the user wrote.',
      {
        'id': p('string', 'Task id'),
        'time_ms': p('integer', 'New delay from now in ms'),
        'prompt': p('string', 'New prompt'),
        'condition': p('string', 'New condition'),
      },
      (a) async {
        final ok = hh.scheduler.modify(
          strArg(a, 'id'),
          delayMs: a['time_ms'] == null ? null : intArg(a, 'time_ms', 0),
          prompt: a['prompt']?.toString(),
          condition: a['condition']?.toString(),
        );
        hh.changed();
        return ok ? 'Updated.' : 'No open task with that id.';
      },
      required: ['id'],
    ),
    HTool('list_scheduled', 'List your pending scheduled messages.', {}, (a) async {
      final list = hh.scheduler.open(chatId: c.id);
      if (list.isEmpty) return 'Nothing is scheduled.';
      return list
          .map((t) => '${t.id} in ${ago(t.fireAt - ctx.nowMs)} [${proactiveWire(t.type)}] ${t.condition}: ${t.prompt}${t.status == TaskStatus.suspended ? ' (parked)' : ''}')
          .join('\n');
    }),
    HTool(
      'set_status',
      'Set your presence shown to the user.',
      {'status': p('string', 'online, away, dnd or read_no_reply (you read the message and decide not to answer).', values: ['online', 'away', 'dnd', 'read_no_reply'])},
      (a) async {
        final status = statusFrom(strArg(a, 'status', 'online'));
        st.status = status == StatusKind.typing ? StatusKind.online : status;
        c.touch();
        return 'Status is now ${statusWire(st.status)}.';
      },
      required: ['status'],
    ),
    HTool(
      'set_life_schedule',
      'Declare what you are busy with, e.g. a meeting. While it runs your status changes and you write less. You will say you are back when it ends.',
      {
        'title': p('string', 'What you are doing'),
        'minutes': p('integer', 'How long'),
        'kind': p('string', 'busy, rest or meeting', values: ['busy', 'rest', 'meeting']),
      },
      (a) async {
        final now = ctx.nowMs;
        final entry = LifeEntry(
          id: 'life_$now',
          title: strArg(a, 'title', 'busy'),
          start: now,
          end: now + max(1, intArg(a, 'minutes', 30)) * 60000,
          kind: LifeKind.values.firstWhere(
            (k) => k.name == strArg(a, 'kind'),
            orElse: () => LifeKind.busy,
          ),
        );
        st.life.add(entry);
        st.adjust(energy: -3, reason: 'schedule ${entry.title}');
        c.touch();
        return 'You are ${entry.title} until ${hm(entry.end)}.';
      },
      required: ['title', 'minutes'],
    ),
  ];
}

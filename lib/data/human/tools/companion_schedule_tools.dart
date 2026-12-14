import '../../conversation/reply_tool.dart';
import '../engine/human_pacing.dart' show humanAgo;
import '../engine/proactive_queue.dart';
import 'companion_tool_context.dart';

/// One `schedule` tool, mounted only while proactive messaging is on.
///
/// Closing the proactive switch removes the tool entirely instead of leaving
/// a visible action that can only refuse. The old clock, queue-listing, status
/// and life-schedule tools were either replaced by the live context or folded
/// into `chat_action`.
List<HTool> companionScheduleTools(CompanionToolContext ctx) {
  if (!ctx.settings.proactive) return const [];
  final hh = ctx.hub;
  return [
    HTool(
      'schedule',
      'Make yourself write to the user later. action create schedules a new '
          'message, update changes a pending one or keeps a parked one alive, '
          'and cancel calls one off.',
      {
        'action': p('string', 'What to do.',
            values: ['create', 'update', 'cancel']),
        'id': p('string', 'Task id, for update or cancel.'),
        'time_ms': p('integer',
            'Delay from now in milliseconds, for create or update.'),
        'prompt': p('string', 'Instruction for your future self.'),
        'condition': p('string',
            'always, user_silent, user_active or ai_free. Default always.'),
        'type': p('string', 'Kind of message, for create.',
            values: [
              'greeting',
              'check_in',
              'reminder',
              'share',
              'apology',
              'continue',
              'break_ice',
              'after_schedule',
              'custom'
            ]),
        'urgent': p('boolean',
            'Only for time critical things, may pass quiet hours when allowed.'),
      },
      (a) async {
        switch (strArg(a, 'action', 'create')) {
          case 'create':
            final delay = intArg(a, 'time_ms', 600000);
            final prompt = strArg(a, 'prompt').trim();
            if (prompt.isEmpty) return 'Error: prompt is required.';
            final t = hh.scheduler.schedule(
              chatId: ctx.chat.id,
              delayMs: delay,
              prompt: prompt,
              condition: strArg(a, 'condition', 'always'),
              type: proactiveTypeOf(strArg(a, 'type', 'custom')),
              urgent: a['urgent'] == true,
            );
            final warn = ctx.settings.inQuietHours(t.fireAt) &&
                    !(t.urgent && ctx.settings.allowUrgent)
                ? ' Note: that moment is inside the user quiet hours, it will be deferred to the morning.'
                : '';
            hh.changed();
          return 'Scheduled ${t.id} for ${DateTime.fromMillisecondsSinceEpoch(t.fireAt).toIso8601String().substring(0, 16)} (in ${humanAgo(delay)}).$warn';
          case 'update':
            final id = strArg(a, 'id').trim();
            if (id.isEmpty) return 'Error: id is required.';
            final ok = hh.scheduler.modify(
              id,
              delayMs: a['time_ms'] == null ? null : intArg(a, 'time_ms', 0),
              prompt: a['prompt']?.toString(),
              condition: a['condition']?.toString(),
            );
            hh.changed();
            return ok ? 'Updated.' : 'No open task with that id.';
          case 'cancel':
            final id = strArg(a, 'id').trim();
            if (id.isEmpty) return 'Error: id is required.';
            final ok = hh.scheduler.cancel(id);
            hh.changed();
            return ok ? 'Cancelled.' : 'No open task with that id.';
          default:
            return 'Error: action must be create, update or cancel.';
        }
      },
      required: ['action'],
    ),
  ];
}

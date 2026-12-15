import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/engine/proactive_queue.dart';
import 'package:paradise/data/human/human_models.dart';

void main() {
  final now = DateTime(2026, 6, 1, 14, 0).millisecondsSinceEpoch;

  HumanSettings cfg() => HumanSettings()
    ..enabled = true
    ..proactive = true
    ..quiet = false;

  test('master proactive switch blocks both reminders and check-ins', () {
    final sched = Scheduler();
    final reminder = sched.schedule(
      chatId: 'c1',
      delayMs: 0,
      prompt: 'take medicine',
      type: ProactiveType.reminder,
      now: now,
    );
    final off = cfg()..proactive = false;
    expect(sched.gate(reminder, HumanState(), off, now).verdict, Verdict.skip);
    expect(sched.gate(reminder, HumanState(), cfg(), now).verdict, Verdict.fire);
  });

  test('reminder tasks serialize cleanly and unknown old statuses degrade', () {
    final sched = Scheduler();
    final task = sched.schedule(
      chatId: 'c1',
      delayMs: 1000,
      prompt: 'pill',
      type: ProactiveType.reminder,
      urgent: true,
      now: now,
    );
    final back =
        ScheduledTask.fromJson(Map<String, dynamic>.from(task.toJson()));
    expect(back.type, ProactiveType.reminder);
    expect(back.chatId, 'c1');
    expect(back.prompt, 'pill');
    expect(back.urgent, isTrue);

    final legacy = ScheduledTask.fromJson({
      'id': 'old1',
      'chatId': 'c1',
      'fireAt': now,
      'prompt': 'old',
      'status': 'suspended',
    });
    expect(legacy.status, TaskStatus.cancelled);
  });
}

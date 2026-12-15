import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/engine/proactive_queue.dart';
import 'package:paradise/data/human/human_models.dart';

void main() {
  final now = DateTime.now().millisecondsSinceEpoch;

  HumanSettings cfg() => HumanSettings()
    ..quietStart = 0
    ..quietEnd = 0
    ..greetMorning = false
    ..greetEvening = false;

  test('a user_silent condition is cancelled by a real user turn', () {
    final sched = Scheduler();
    final task = sched.schedule(
      chatId: 'c1',
      delayMs: 0,
      prompt: 'check in',
      condition: 'user_silent',
      type: ProactiveType.checkin,
      now: now,
    );
    final s = HumanState()..lastUserAt = now - 1000;
    expect(sched.conditionHolds(task, s, now), isTrue);
    s.noteUser(now + 1);
    expect(sched.conditionHolds(task, s, now + 2), isFalse);
  });

  test('the unified gate blocks optional proactive checks when master is off',
      () {
    final sched = Scheduler();
    final task = sched.schedule(
        chatId: 'c1',
        delayMs: 0,
        prompt: 'g',
        type: ProactiveType.greeting,
        now: now);
    final off = cfg()..proactive = false;
    expect(sched.gate(task, HumanState(), off, now).verdict, Verdict.skip);
  });

  test('explicit reminders and clingy tasks still pass gate unless DND/quiet',
      () {
    final sched = Scheduler();
    final reminder = sched.schedule(
        chatId: 'c1',
        delayMs: 0,
        prompt: 'take medicine',
        type: ProactiveType.reminder,
        now: now);
    final off = cfg()..proactive = false;
    expect(sched.gate(reminder, HumanState(), off, now).verdict, Verdict.fire);
    off.dnd = true;
    expect(sched.gate(reminder, HumanState(), off, now).verdict, Verdict.skip);
  });

  test('reminder tasks serialize with a stable wire type', () {
    final sched = Scheduler();
    final task = sched.schedule(
        chatId: 'c1',
        delayMs: 1000,
        prompt: 'pill',
        type: ProactiveType.reminder,
        now: now);
    final back =
        ScheduledTask.fromJson(Map<String, dynamic>.from(task.toJson()));
    expect(back.type, ProactiveType.reminder);
    expect(back.chatId, 'c1');
    expect(back.prompt, 'pill');
  });
}

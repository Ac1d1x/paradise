import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/human/engine/proactive_queue.dart';

void main() {
  final now = DateTime.now().millisecondsSinceEpoch;

  HumanSettings cfg() => HumanSettings()
    ..quietStart = 0
    ..quietEnd = 0
    ..greetMorning = false
    ..greetEvening = false;

  test('personaOnly leaves the stage to the character card', () {
    final s = HumanState()
      ..userMsgs = 500
      ..interactionMin = 5000
      ..stage = Stage.stranger;
    s.tick(now);
    expect(s.stage, Stage.stranger);
  });

  test('milestone advances only on discrete interaction milestones', () {
    final s = HumanState()..userMsgs = 20;
    s.tick(now, mode: StageMode.milestone);
    expect(s.stage, Stage.acquaintance);

    s
      ..userMsgs = 100
      ..interactionMin = 240;
    s.tick(now + 1, mode: StageMode.milestone);
    expect(s.stage, Stage.close);
  });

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
    s.noteUser('hi', now + 1);
    expect(sched.conditionHolds(task, s, now + 2), isFalse);
  });

  test('the unified gate blocks proactive when the master is off', () {
    final sched = Scheduler();
    final task = sched.schedule(
        chatId: 'c1',
        delayMs: 0,
        prompt: 'r',
        type: ProactiveType.reminder,
        now: now);
    final off = cfg()..proactive = false;
    expect(sched.gate(task, HumanState(), off, now).verdict, Verdict.skip);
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

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/human/engine/proactive_queue.dart';
import 'package:paradise/data/models.dart';

void main() {
  final t0 = DateTime.now().millisecondsSinceEpoch;

  Persona clingy({int silentMin = 90, bool cap = false, int max = 3}) =>
      Persona(
        name: 'x',
        prompt: 'p',
        color: 0,
        clingy: true,
        clingySilentMin: silentMin,
        clingyCap: cap,
        clingyMax: max,
      );

  HumanState state({
    int lastUser = 0,
    int lastAi = 0,
    int consecutive = 0,
    Stage stage = Stage.close,
  }) =>
      HumanState()
        ..stage = stage
        ..lastUserAt = lastUser
        ..lastAiAt = lastAi
        ..consecutiveProactive = consecutive;

  HumanSettings quietCfg() => HumanSettings()
    ..greetMorning = false
    ..greetEvening = false
    ..icebreakDays = 1 << 30;

  List<ScheduledTask> tick(
          Scheduler sched, HumanState s, Persona p, int now) =>
      sched.autoTasks(
          chatId: 'c1', s: s, cfg: quietCfg(), now: now, persona: p);

  test('an ordinary persona queues no check-in', () {
    final sched = Scheduler();
    final quiet = Persona(name: 'x', prompt: 'p', color: 0);
    expect(
        tick(sched,
            state(lastUser: t0 - 3 * 86400000, lastAi: t0 - 3 * 86400000),
            quiet,
            t0),
        isEmpty);
  });

  test('a check-in waits for the full silence', () {
    final sched = Scheduler();
    final p = clingy();
    expect(tick(sched, state(lastUser: t0 - 89 * 60000), p, t0), isEmpty);
    final out = tick(sched, state(lastUser: t0 - 91 * 60000), p, t0);
    expect(out, hasLength(1));
    expect(out.single.type, ProactiveType.checkin);
    expect(out.single.condition, 'user_silent');
    expect(out.single.tag, 'clingy:c1');
  });

  test('the silence restarts at the assistant own last word', () {
    final sched = Scheduler();
    final p = clingy();
    final s = state(lastUser: t0 - 120 * 60000, lastAi: t0 - 10 * 60000);
    expect(tick(sched, s, p, t0), isEmpty);
  });

  test('personaOnly does not impose a stage restriction', () {
    final sched = Scheduler();
    final p = clingy();
    expect(
        tick(sched,
            state(lastUser: t0 - 3 * 86400000, stage: Stage.stranger), p, t0),
        hasLength(1));
    final sched2 = Scheduler();
    expect(tick(sched2, state(), p, t0), isEmpty,
        reason: 'no user message yet, nothing to miss');
  });

  test('at most one open check-in per chat', () {
    final sched = Scheduler();
    final p = clingy();
    final s = state(lastUser: t0 - 3 * 86400000);
    expect(tick(sched, s, p, t0), hasLength(1));
    expect(tick(sched, s, p, t0), isEmpty);
    sched.tasks.single.status = TaskStatus.done;
    expect(tick(sched, s, p, t0), hasLength(1));
  });

  test('the cap counts consecutive proactive messages', () {
    final sched = Scheduler();
    final p = clingy(cap: true, max: 2);
    expect(
        tick(sched, state(lastUser: t0 - 3 * 86400000, consecutive: 2), p, t0),
        isEmpty);
    expect(
        tick(sched, state(lastUser: t0 - 3 * 86400000, consecutive: 1), p, t0),
        hasLength(1));
  });

  test('a user message refreshes the count and the silence', () {
    final s = state(lastUser: t0 - 3 * 86400000, consecutive: 5);
    s.noteUser('hi', t0);
    expect(s.consecutiveProactive, 0);
    expect(s.silence(t0), 0);
  });

  test('the gate honours the persona cap override', () {
    final sched = Scheduler();
    final cfg = HumanSettings()
      ..quietStart = 0
      ..quietEnd = 0;
    final s = state(consecutive: 2);
    final task = sched.schedule(
        chatId: 'c1',
        delayMs: 0,
        prompt: 'r',
        type: ProactiveType.reminder,
        now: t0);
    expect(sched.gate(task, s, cfg, t0).verdict, Verdict.fire);
    expect(sched.gate(task, s, cfg, t0, maxConsecutive: 2).verdict,
        Verdict.skip);
    expect(sched.gate(task, s, cfg, t0, maxConsecutive: 5).verdict,
        Verdict.fire);
  });

  test('an answered check-in does not immediately queue the next one', () {
    final sched = Scheduler();
    final p = clingy();
    final s = state(lastUser: t0 - 3 * 86400000);
    expect(tick(sched, s, p, t0), hasLength(1));
    s.noteAi(t0, proactive: true);
    sched.tasks.single.status = TaskStatus.done;
    expect(tick(sched, s, p, t0), isEmpty);
    expect(tick(sched, s, p, t0 + 91 * 60000), hasLength(1));
  });

  test('a user message never parks or drops an explicit reminder', () {
    final sched = Scheduler();
    final reminder = sched.schedule(
        chatId: 'c1',
        delayMs: 1000,
        prompt: 'take medicine',
        type: ProactiveType.reminder,
        now: t0);
    final checkin = sched.schedule(
        chatId: 'c1',
        delayMs: 1000,
        prompt: 'how are you',
        type: ProactiveType.checkin,
        now: t0);

    expect(sched.suspendForChat('c1'), 1);
    expect(reminder.status, TaskStatus.pending);
    expect(checkin.status, TaskStatus.suspended);
    expect(sched.settleSuspended('c1'), 1);
    expect(reminder.status, TaskStatus.pending,
        reason: 'chat activity must not delete a user reminder');
  });

  test('quiet hours defer a reminder unless urgent is allowed', () {
    final sched = Scheduler();
    final night = DateTime(2026, 1, 1, 23, 30).millisecondsSinceEpoch;
    final cfg = HumanSettings()
      ..quietStart = 22 * 60
      ..quietEnd = 8 * 60
      ..allowUrgent = false;
    final s = state(lastUser: night - 3600000);
    final reminder = sched.schedule(
        chatId: 'c1',
        delayMs: 0,
        prompt: 'r',
        type: ProactiveType.reminder,
        now: night);
    expect(sched.gate(reminder, s, cfg, night).verdict, Verdict.defer);
    reminder.urgent = true;
    expect(sched.gate(reminder, s, cfg, night).verdict, Verdict.defer);
    cfg.allowUrgent = true;
    expect(sched.gate(reminder, s, cfg, night).verdict, Verdict.fire);
  });

  test('persona json keeps old cards quiet and round trips the new fields', () {
    final old = Persona.fromJson({'name': 'a', 'prompt': 'b', 'color': 1});
    expect(old.clingy, isFalse);
    expect(old.clingySilentMin, 90);
    final p = clingy(silentMin: 30, cap: true, max: 5);
    final back = Persona.fromJson(p.toJson());
    expect(back.clingy, isTrue);
    expect(back.clingySilentMin, 30);
    expect(back.clingyCap, isTrue);
    expect(back.clingyMax, 5);
  });
}

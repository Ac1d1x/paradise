import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/engine/proactive_queue.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/models.dart';

void main() {
  final dayNoon = DateTime(2026, 6, 1, 12, 0).millisecondsSinceEpoch;

  HumanSettings cfgNoQuiet() => HumanSettings()
    ..enabled = true
    ..proactive = true
    ..quiet = false
    ..maxConsecutive = 2;

  test('nextCheckinTargetMs respects frequency bounds and skips off', () {
    final cfg = cfgNoQuiet();
    expect(
      nextCheckinTargetMs(
        freq: ProactiveFreq.off,
        baseMs: dayNoon,
        cfg: cfg,
        rng: Random(1),
      ),
      0,
    );

    final freqTarget = nextCheckinTargetMs(
      freq: ProactiveFreq.frequent,
      baseMs: dayNoon,
      cfg: cfg,
      rng: Random(42),
    );
    final freqMin = (freqTarget - dayNoon) ~/ 60000;
    expect(freqMin, inInclusiveRange(40, 90));

    final occTarget = nextCheckinTargetMs(
      freq: ProactiveFreq.occasional,
      baseMs: dayNoon,
      cfg: cfg,
      rng: Random(42),
    );
    final occMin = (occTarget - dayNoon) ~/ 60000;
    expect(occMin, inInclusiveRange(8 * 60, 20 * 60));
  });

  test('nextCheckinTargetMs shifts targets out of quiet hours', () {
    final night = DateTime(2026, 6, 1, 23, 0).millisecondsSinceEpoch;
    final cfg = HumanSettings()
      ..quiet = true
      ..quietStart = 23 * 60
      ..quietEnd = 8 * 60;
    final target = nextCheckinTargetMs(
      freq: ProactiveFreq.frequent,
      baseMs: night,
      cfg: cfg,
      rng: Random(7),
    );
    final dt = DateTime.fromMillisecondsSinceEpoch(target);
    expect(dt.hour, 8);
    expect(dt.minute, inInclusiveRange(5, 25));
  });

  test('gate respects master enabled, proactive toggle, cap, and quiet hours', () {
    final sched = Scheduler();
    final cfg = cfgNoQuiet();
    final state = HumanState()..consecutiveProactive = 2;

    final checkin = ScheduledTask(
      id: 'c',
      chatId: 'c1',
      fireAt: dayNoon,
      prompt: 'hi',
      createdAt: dayNoon,
      type: ProactiveType.checkin,
    );
    expect(sched.gate(checkin, state, cfg, dayNoon).verdict, Verdict.skip);

    // Explicit reminders are not blocked by organic consecutive cap.
    final reminder = sched.schedule(
      chatId: 'c1',
      delayMs: 0,
      prompt: 'take medicine',
      type: ProactiveType.reminder,
      now: dayNoon,
    );
    expect(sched.gate(reminder, state, cfg, dayNoon).verdict, Verdict.fire);

    // Turning off master human or proactive switch blocks everything.
    cfg.proactive = false;
    expect(sched.gate(reminder, state, cfg, dayNoon).verdict, Verdict.skip);
    cfg.proactive = true;
    cfg.enabled = false;
    expect(sched.gate(reminder, state, cfg, dayNoon).verdict, Verdict.skip);
  });

  test('quiet hours defer normal reminders while urgent reminders pass through', () {
    final sched = Scheduler();
    final night = DateTime(2026, 6, 1, 23, 30).millisecondsSinceEpoch;
    final cfg = HumanSettings()
      ..quiet = true
      ..quietStart = 22 * 60
      ..quietEnd = 8 * 60;
    final reminder = sched.schedule(
      chatId: 'c1',
      delayMs: 0,
      prompt: 'pill',
      type: ProactiveType.reminder,
      now: night,
    );
    expect(sched.gate(reminder, HumanState(), cfg, night).verdict, Verdict.defer);
    reminder.urgent = true;
    expect(sched.gate(reminder, HumanState(), cfg, night).verdict, Verdict.fire);
  });

  test('user message resets consecutiveProactive and nextCheckinAt', () {
    final s = HumanState()
      ..lastUserAt = dayNoon - 3600000
      ..consecutiveProactive = 3
      ..nextCheckinAt = dayNoon + 60000;
    s.noteUser(dayNoon);
    expect(s.consecutiveProactive, 0);
    expect(s.nextCheckinAt, 0);
    expect(s.silence(dayNoon), 0);
  });

  test('noteAi updates lastAiAt without inflating consecutiveProactive', () {
    final s = HumanState();
    s.noteAi(dayNoon);
    s.noteAi(dayNoon + 1000);
    s.noteAi(dayNoon + 2000);
    expect(s.consecutiveProactive, 0);
    expect(s.lastAiAt, dayNoon + 2000);
  });

  test('persona json defaults to off, migrates legacy clingy, and round trips', () {
    final old = Persona.fromJson({'name': 'a', 'prompt': 'b', 'color': 1});
    expect(old.proactiveFreq, ProactiveFreq.off);

    final legacyFrequent = Persona.fromJson({
      'name': 'a',
      'prompt': 'b',
      'color': 1,
      'clingy': true,
      'clingySilentMin': 60,
    });
    expect(legacyFrequent.proactiveFreq, ProactiveFreq.frequent);

    final legacyOccasional = Persona.fromJson({
      'name': 'a',
      'prompt': 'b',
      'color': 1,
      'clingy': true,
      'clingySilentMin': 480,
    });
    expect(legacyOccasional.proactiveFreq, ProactiveFreq.occasional);

    final p = Persona(
      name: 'a',
      prompt: 'b',
      color: 1,
      proactiveFreq: ProactiveFreq.occasional,
    );
    final back = Persona.fromJson(p.toJson());
    expect(back.proactiveFreq, ProactiveFreq.occasional);
  });
}

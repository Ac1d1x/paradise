import 'dart:async';
import 'dart:math' show max;

import '../../conversation/reply_run.dart';
import '../../models.dart';
import '../hub.dart';
import '../notifications.dart';
import 'proactive_queue.dart';

/// The one proactive heartbeat. It creates only reminders, greetings and
/// check-ins, applies the same gate to all three, and delegates the words to
/// the shared reply pipeline.
class ProactiveEngine {
  ProactiveEngine({
    required this.hub,
    required this.chats,
    required this.latestChat,
    required this.activeRuns,
    required this.nowMs,
    required this.reply,
  });

  final HumanHub? Function() hub;
  final Iterable<Chat> Function() chats;
  final Chat? Function() latestChat;
  final Map<String, ConversationRun> activeRuns;
  final int Function() nowMs;
  final Future<bool> Function(Chat,
      {ScheduledTask? task, String? clingyNote}) reply;

  Future<void> humanTick() async {
    final hh = hub();
    if (hh == null) return;
    if (hh.ticking) return;
    if (!hh.settings.enabled) {
      await runClingyHeadless();
      return;
    }
    hh.ticking = true;
    try {
      var now = nowMs();
      hh.memory.decay(now: now);
      for (final c in chats()) {
        c.human.tick(now, mode: hh.settings.stageMode);
        hh.scheduler.autoTasks(
          chatId: c.id,
          s: c.human,
          cfg: hh.settings,
          now: now,
          persona: c.persona,
        );
      }
      for (final m in hh.memory.dueReminders(now)) {
        final target = (m.chatId == null
                ? latestChat()
                : chats().where((c) => c.id == m.chatId).firstOrNull) ??
            latestChat();
        if (target == null) continue;
        m.reminded = true;
        hh.scheduler.schedule(
          chatId: target.id,
          delayMs: 0,
          prompt: 'Reminder due: ${m.content}',
          type: ProactiveType.reminder,
          urgent: true,
          now: now,
        );
      }
      for (final task in hh.scheduler.due(now)) {
        if (activeRuns.containsKey(task.chatId)) continue;
        final c = chats().where((e) => e.id == task.chatId).firstOrNull;
        if (c == null) {
          task.status = TaskStatus.cancelled;
          task.note = 'chat is gone';
          continue;
        }
        now = nowMs();
        final gate = hh.scheduler.gate(
          task,
          c.human,
          hh.settings,
          now,
          maxConsecutive:
              c.persona.clingyCap ? c.persona.clingyMax : null,
        );
        hh.logGate(
            '${c.persona.name} ${task.id} [${proactiveWire(task.type)}] -> ${gate.verdict.name}: ${gate.reason}');
        if (gate.verdict == Verdict.skip) {
          task.status = TaskStatus.skipped;
          task.note = gate.reason;
        } else if (gate.verdict == Verdict.defer) {
          task.fireAt = max(gate.until, now + 60000);
          task.note = 'deferred: ${gate.reason}';
        } else {
          await _fire(task, c);
        }
      }
      hh.scheduler.trim();
      hh.changed();
      unawaited(syncNudges());
    } finally {
      hh.ticking = false;
    }
  }

  Future<void> _fire(ScheduledTask task, Chat c) async {
    final hh = hub()!;
    task.status = TaskStatus.firing;
    unawaited(Notifier.instance.cancel('task_${task.id}'));
    final ok = await reply(c, task: task);
    task.firedAt = nowMs();
    if (ok) {
      task.status = TaskStatus.done;
    } else {
      task.failures++;
      if (task.failures >= 3) {
        task.status = TaskStatus.failed;
      } else {
        task.status = TaskStatus.pending;
        task.fireAt = nowMs() + task.failures * 2 * 60000;
      }
    }
    hh.changed();
  }

  bool _clingyDue(Chat c, Persona p, int now) {
    if (!p.clingy || p.clingySilentMin <= 0 || c.muted) return false;
    if (activeRuns.containsKey(c.id) || c.msgs.isEmpty) return false;
    final newest = c.msgs.last.time;
    final silentFor =
        now - (newest > c.human.lastAiAt ? newest : c.human.lastAiAt);
    if (silentFor < p.clingySilentMin * 60000) return false;
    if (p.clingyCap) {
      var proactive = 0;
      for (final m in c.msgs.reversed) {
        if (m.service) continue;
        if (m.out) break;
        proactive++;
      }
      if (proactive >= p.clingyMax) return false;
    }
    return true;
  }

  Future<void> runClingyHeadless() async {
    final now = nowMs();
    for (final c in chats()) {
      if (_clingyDue(c, c.persona, now)) {
        await _clingyFire(c, c.persona, notify: true);
      }
    }
  }

  Future<void> _clingyFire(Chat c, Persona p, {bool notify = false}) async {
    // The nudge rides the same pipeline as a normal reply: one system
    // prefix, one capability set, one prepared history. Only this turn-local
    // note tells the model why nobody just spoke.
    await reply(
      c,
      clingyNote:
          '[The user has been quiet for about ${p.clingySilentMin} minutes. '
          'You miss them. Send one short, natural check-in in your own tone. '
          'Do not mention this note.]',
    );
  }

  Future<void> triggerTaskNow(String id) async {
    final hh = hub();
    final task = hh?.scheduler.byId(id);
    if (hh == null || task == null || !task.open) return;
    final c = chats().where((e) => e.id == task.chatId).firstOrNull;
    if (c == null || activeRuns.containsKey(c.id)) return;
    hh.logGate('manual trigger of ${task.id}');
    await _fire(task, c);
  }

  Future<void> runDueHeadless() async {
    await Notifier.instance.init();
    final hh = hub();
    if (hh == null) return;
    hh.onNotify = (chatId, msgId, title, body) =>
        unawaited(Notifier.instance.show(msgId, title, body));
    hh.onCancelNotify = (msgId) => unawaited(Notifier.instance.cancel(msgId));
    await humanTick();
    await syncNudges();
  }

  Future<void> syncNudges() async {
    final hh = hub();
    if (hh == null) return;
    for (final t in hh.scheduler.tasks) {
      final key = 'task_${t.id}';
      if (t.open) {
        final c = chats().where((e) => e.id == t.chatId).firstOrNull;
        await Notifier.instance.schedule(
          key,
          t.fireAt + 20000,
          c?.persona.name ?? 'Message',
          'tap to open the chat',
        );
      } else if (t.status != TaskStatus.firing) {
        await Notifier.instance.cancel(key);
      }
    }
  }
}

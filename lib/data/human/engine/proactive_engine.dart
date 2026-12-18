import 'dart:async';
import 'dart:math' show Random, max;

import '../../../l10n/x.dart';
import '../../conversation/reply_run.dart';
import '../../models.dart';
import '../hub.dart';
import '../notifications.dart';
import 'human_pacing.dart' show humanAgo;
import 'proactive_queue.dart';

/// Single proactive heartbeat for explicit `remind` reminders and organic
/// per-persona check-ins.
class ProactiveEngine {
  ProactiveEngine({
    required this.hub,
    required this.chats,
    required this.activeRuns,
    required this.nowMs,
    required this.reply,
    Random? rng,
  }) : _rng = rng;

  final HumanHub? Function() hub;
  final Iterable<Chat> Function() chats;
  final Map<String, ConversationRun> activeRuns;
  final int Function() nowMs;
  final Future<bool> Function(Chat chat, ScheduledTask task) reply;
  final Random? _rng;

  String? _lastNudgeSig;
  Future<void> _notifications = Future.value();

  Future<void> tick() async {
    final hh = hub();
    if (hh == null || hh.ticking) return;
    if (!hh.settings.promptEnabled || !hh.settings.proactive) {
      await syncNudges();
      return;
    }
    hh.ticking = true;
    try {
      var now = nowMs();
      var tasksChanged = false;

      // 1. Explicit due reminders first.
      for (final task in hh.scheduler.due(now)) {
        if (activeRuns.containsKey(task.chatId)) continue;
        final c = chats().where((e) => e.id == task.chatId).firstOrNull;
        if (c == null) {
          task.status = TaskStatus.cancelled;
          task.note = 'chat is gone';
          tasksChanged = true;
          continue;
        }
        if (c.muted) {
          task.status = TaskStatus.cancelled;
          task.note = 'chat is muted';
          tasksChanged = true;
          continue;
        }
        now = nowMs();
        final gate = hh.scheduler.gate(task, c.human, hh.settings, now);
        if (gate.verdict == Verdict.skip) {
          task.status = TaskStatus.cancelled;
          task.note = gate.reason;
          tasksChanged = true;
        } else if (gate.verdict == Verdict.defer) {
          task.fireAt = max(gate.until, now + 60000);
          task.note = 'deferred: ${gate.reason}';
          tasksChanged = true;
        } else {
          await _fireReminder(task, c);
          tasksChanged = true;
        }
      }

      // 2. Organic per-persona check-ins (only for opted-in, non-empty, unmuted chats).
      now = nowMs();
      for (final c in chats().toList()) {
        if (!chats().contains(c)) continue;
        if (c.muted || activeRuns.containsKey(c.id)) continue;
        _syncTimestamps(c);
        final freq = c.persona.proactiveFreq;
        if (freq == ProactiveFreq.off) {
          if (c.human.nextCheckinAt != 0) {
            c.human.nextCheckinAt = 0;
            c.touch();
          }
          continue;
        }
        if (c.human.lastUserAt <= 0) continue;
        if (c.human.consecutiveProactive >= hh.settings.maxConsecutive) {
          continue;
        }

        final base = max(c.human.lastUserAt, c.human.lastAiAt);
        if (c.human.nextCheckinAt <= base) {
          c.human.nextCheckinAt = nextCheckinTargetMs(
            freq: freq,
            baseMs: base,
            cfg: hh.settings,
            rng: _rng,
          );
          c.touch();
        }
        if (c.human.nextCheckinAt <= 0 || now < c.human.nextCheckinAt) continue;

        final transient = ScheduledTask(
          id: 'chk_${c.id}_$now',
          chatId: c.id,
          fireAt: now,
          prompt:
              'You last talked ${humanAgo(now - base)} ago. Reach out naturally in your own tone.',
          createdAt: now,
          type: ProactiveType.checkin,
        );
        final gate = hh.scheduler.gate(transient, c.human, hh.settings, now);
        if (gate.verdict == Verdict.defer) {
          c.human.nextCheckinAt = max(gate.until, now + 60000);
          c.touch();
          continue;
        }
        if (gate.verdict != Verdict.fire) continue;

        final state = c.human;
        final ok = await reply(c, transient);
        if (!identical(c.human, state) || !chats().contains(c)) continue;
        if (ok) {
          c.human.consecutiveProactive++;
          c.human.nextCheckinAt = 0;
          c.touch();
        } else {
          // Back off 15 minutes before retrying a failed organic check-in.
          c.human.nextCheckinAt = nowMs() + 15 * 60000;
          c.touch();
        }
      }

      hh.scheduler.trim();
      if (tasksChanged) {
        hh.changed(tasks: true);
      }
      await syncNudges();
    } finally {
      hh.ticking = false;
    }
  }

  /// Syncs only [lastUserAt] and [lastAiAt] from real messages.
  /// Never derives [consecutiveProactive] from split bubbles.
  void _syncTimestamps(Chat c) {
    if (c.msgs.isEmpty) return;
    final st = c.human;
    var lastUser = st.lastUserAt;
    var lastAi = st.lastAiAt;
    for (final m in c.msgs.reversed) {
      if (m.service) continue;
      if (m.out) {
        if (m.time > lastUser) lastUser = m.time;
        break;
      }
      if (m.time > lastAi) lastAi = m.time;
    }
    st.lastUserAt = lastUser;
    st.lastAiAt = lastAi;
  }

  Future<void> _fireReminder(ScheduledTask task, Chat c) async {
    final hh = hub()!;
    if (!hh.scheduler.tasks.contains(task) ||
        !task.open ||
        c.muted ||
        activeRuns.containsKey(c.id) ||
        hh.scheduler.gate(task, c.human, hh.settings, nowMs()).verdict !=
            Verdict.fire) {
      return;
    }
    task.status = TaskStatus.firing;

    hh.changed(tasks: true);
    try {
      await hh.flush();
    } catch (_) {
      task.status = TaskStatus.pending;
      hh.changed(tasks: true);
      rethrow;
    }
    if (!hh.scheduler.tasks.contains(task) || !chats().contains(c)) return;
    var ok = false;
    try {
      if (!c.muted &&
          !activeRuns.containsKey(c.id) &&
          hh.scheduler.gate(task, c.human, hh.settings, nowMs()).verdict ==
              Verdict.fire) {
        ok = await reply(c, task);
      }
    } finally {
      if (hh.scheduler.tasks.contains(task)) {
        task.firedAt = nowMs();
        if (ok) {
          task.status = TaskStatus.done;
          c.human.consecutiveProactive++;
          c.touch();
        } else {
          task.failures++;
          if (task.failures >= 3) {
            task.status = TaskStatus.failed;
          } else {
            task.status = TaskStatus.pending;
            task.fireAt = nowMs() + task.failures * 2 * 60000;
          }
        }
        hh.changed(tasks: true);
        await hh.flush();
      }
    }
  }

  Future<void> triggerTaskNow(String id) async {
    final hh = hub();
    final task = hh?.scheduler.byId(id);
    if (hh == null || task == null || !task.open || hh.ticking) {
      return;
    }
    final c = chats().where((e) => e.id == task.chatId).firstOrNull;
    if (c == null || activeRuns.containsKey(c.id)) return;
    hh.ticking = true;
    try {
      await _fireReminder(task, c);
      await syncNudges(force: true);
    } finally {
      hh.ticking = false;
    }
  }

  Future<void> runDueHeadless() async {
    final hh = hub();
    if (hh == null || !hh.settings.promptEnabled || !hh.settings.proactive) {
      return;
    }
    hh.onNotify = (chatId, msgId, title, body) =>
        unawaited(Notifier.instance.show(msgId, title, body, payload: chatId));
    hh.onCancelNotify = (msgId) => unawaited(Notifier.instance.cancel(msgId));
    await tick();
    await syncNudges(force: true);
  }

  Future<void> _cancelAllNudges(HumanHub hh) async {
    if (_lastNudgeSig == 'off') return;
    for (final t in hh.scheduler.tasks.toList()) {
      await Notifier.instance.cancel('task_${t.id}');
    }
    _lastNudgeSig = 'off';
  }

  /// Syncs OS scheduled notifications ONLY when the open reminder set changes.
  Future<void> syncNudges({bool force = false}) {
    final job = _notifications.then((_) => _sync(force));
    _notifications = job.catchError((Object _) {});
    return job;
  }

  Future<void> _sync(bool force) async {
    final hh = hub();
    if (hh == null) return;
    if (!hh.settings.promptEnabled || !hh.settings.proactive) {
      await _cancelAllNudges(hh);
      return;
    }
    final open = hh.scheduler.open();
    final sig = open.map((t) => '${t.id}:${t.fireAt}').join('|');
    if (!force && sig == _lastNudgeSig) return;

    final now = nowMs();
    for (final t in hh.scheduler.tasks.toList()) {
      final key = 'task_${t.id}';
      if (t.open && t.fireAt > now - 60000) {
        final c = chats().where((e) => e.id == t.chatId).firstOrNull;
        final preview = t.prompt.trim().isNotEmpty
            ? t.prompt.trim()
            : L10n.current.proactiveNotifTap;
        if (c == null || !hh.scheduler.tasks.contains(t)) continue;
        await Notifier.instance.schedule(
          key,
          max(t.fireAt + 15000, now + 5000),
          c.persona.name,
          preview,
          payload: t.chatId,
        );
        if (!hh.scheduler.tasks.contains(t)) {
          await Notifier.instance.cancel(key);
        }
      } else {
        await Notifier.instance.cancel(key);
      }
    }
    _lastNudgeSig = sig;
  }
}

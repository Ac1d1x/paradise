import 'dart:async';
import 'dart:convert';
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
  final Future<ReplyOutcome> Function(Chat chat, ScheduledTask task) reply;
  final _claims = <String, Future<void>>{};
  static const _maxConcurrent = 3;
  bool paused = false;

  Future<void> drain([Set<String>? ids]) async {
    await Future.wait([
      for (final entry in _claims.entries)
        if (ids == null || ids.contains(entry.key)) entry.value
    ]);
    await _notifications;
  }

  bool _available(Chat c) =>
      !paused &&
      _claims.length < _maxConcurrent &&
      !_claims.containsKey(c.id) &&
      !activeRuns.containsKey(c.id);

  Future<void> _claim(Chat c, Future<void> Function() work) {
    final job = Future.microtask(work).whenComplete(() {
      _claims.remove(c.id);
    });
    _claims[c.id] = job;
    return job;
  }

  final Random? _rng;

  String? _lastNudgeSig;
  Future<void> _notifications = Future.value();

  Future<void> tick() async {
    final hh = hub();
    if (hh == null || paused) return;
    final jobs = <Future<void>>[];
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
      if (!_available(c)) continue;
      if (c.muted || !hh.settings.proactiveEnabled) {
        final reason = c.muted ? 'chat is muted' : 'proactive messages are off';
        if (task.note != reason) {
          task.note = reason;
          tasksChanged = true;
        }
        continue;
      }
      now = nowMs();
      final gate = hh.scheduler.gate(task, c.human, hh.settings, now);
      if (gate.verdict == Verdict.skip) {
        task.note = gate.reason;
        tasksChanged = true;
      } else if (gate.verdict == Verdict.defer) {
        task.fireAt = max(gate.until, now + 60000);
        task.note = 'deferred: ${gate.reason}';
        tasksChanged = true;
      } else {
        jobs.add(_claim(c, () => _fireReminder(task, c)));
      }
    }

    // 2. Organic per-persona check-ins (only for opted-in, non-empty, unmuted chats).
    now = nowMs();
    for (final c in chats().toList()) {
      if (!hh.settings.proactiveEnabled || !_available(c) || c.muted) continue;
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

      jobs.add(_claim(c, () async {
        if (paused ||
            c.muted ||
            !chats().contains(c) ||
            !hh.settings.proactiveEnabled) {
          return;
        }
        final state = c.human;
        final outcome = await reply(c, transient);
        if (!identical(c.human, state) || !chats().contains(c)) return;
        if (outcome == ReplyOutcome.delivered) {
          state.consecutiveProactive++;
          state.nextCheckinAt = 0;
        } else if (outcome == ReplyOutcome.failed ||
            outcome == ReplyOutcome.silent) {
          state.nextCheckinAt = nowMs() + 15 * 60000;
        }
        c.touch();
      }));
    }
    hh.scheduler.trim();
    if (tasksChanged) hh.changed(tasks: true);
    await Future.wait(jobs);
    await syncNudges();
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
        !chats().contains(c) ||
        paused) {
      return;
    }
    final gate = hh.scheduler.gate(task, c.human, hh.settings, nowMs());
    if (c.muted || gate.verdict != Verdict.fire) {
      task.note = c.muted ? 'chat is muted' : gate.reason;
      hh.changed(tasks: true);
      return;
    }
    if (activeRuns.containsKey(c.id)) return;
    task.status = TaskStatus.firing;

    hh.changed(tasks: true);
    try {
      await hh.flush();
    } catch (_) {
      task.status = TaskStatus.pending;
      hh.changed(tasks: true);
      rethrow;
    }
    if (!hh.scheduler.tasks.contains(task)) return;
    final state = c.human;
    var outcome = ReplyOutcome.busy;
    try {
      if (!paused &&
          chats().contains(c) &&
          !c.muted &&
          !activeRuns.containsKey(c.id) &&
          hh.scheduler.gate(task, c.human, hh.settings, nowMs()).verdict ==
              Verdict.fire) {
        outcome = await reply(c, task);
      }
    } catch (error) {
      task.note = '$error';
      outcome = ReplyOutcome.failed;
    }
    if (!hh.scheduler.tasks.contains(task) ||
        task.status != TaskStatus.firing) {
      return;
    }
    task.status = TaskStatus.pending;
    switch (outcome) {
      case ReplyOutcome.delivered:
        task.firedAt = nowMs();
        task.status = TaskStatus.done;
        if (identical(state, c.human) && chats().contains(c)) {
          state.consecutiveProactive++;
          c.touch();
        }
      case ReplyOutcome.failed:
        task.failures++;
        if (task.failures >= 3) {
          task.status = TaskStatus.failed;
        } else {
          task.fireAt = nowMs() + task.failures * 2 * 60000;
        }
      case ReplyOutcome.silent:
        task.note = 'the assistant chose to stay silent';
        task.fireAt = nowMs() + 15 * 60000;
      case ReplyOutcome.cancelled:
      case ReplyOutcome.busy:
        task.note = outcome.name;
    }
    hh.changed(tasks: true);
    await hh.flush();
  }

  Future<void> triggerTaskNow(String id) async {
    final task = hub()?.scheduler.byId(id);
    if (task == null || !task.open) return;
    final c = chats().where((e) => e.id == task.chatId).firstOrNull;
    if (c == null || !_available(c)) return;
    await _claim(c, () => _fireReminder(task, c));
    await syncNudges(force: true);
  }

  Future<void> runDueHeadless() async {
    final hh = hub();
    if (hh == null || !hh.settings.proactiveEnabled) {
      return;
    }
    hh.onNotify = (chatId, msgId, title, body) =>
        unawaited(Notifier.instance.show(msgId, title, body, payload: chatId));
    hh.onCancelNotify = (msgId) => unawaited(Notifier.instance.cancel(msgId));
    await tick();
    await syncNudges(force: true);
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
    final now = nowMs();
    final plan =
        <String, ({int at, String title, String body, String chatId})?>{};
    for (final task in hh.scheduler.tasks) {
      final c = chats().where((c) => c.id == task.chatId).firstOrNull;
      final schedule = hh.settings.proactiveEnabled &&
          task.open &&
          task.fireAt > now - 60000 &&
          c != null &&
          !c.muted;
      plan['task_${task.id}'] = schedule
          ? (
              at: task.fireAt,
              title: c.persona.name,
              body: task.prompt.trim().isEmpty
                  ? L10n.current.proactiveNotifTap
                  : task.prompt.trim(),
              chatId: c.id
            )
          : null;
    }
    final sig = jsonEncode({
      for (final item in plan.entries)
        item.key: item.value == null
            ? null
            : [
                item.value!.at,
                item.value!.title,
                item.value!.body,
                item.value!.chatId
              ]
    });
    if (!force && sig == _lastNudgeSig) return;
    var success = true;
    for (final entry in plan.entries) {
      final n = entry.value;
      final done = n == null
          ? await Notifier.instance.cancel(entry.key)
          : await Notifier.instance.schedule(
              entry.key, max(n.at + 15000, now + 5000), n.title, n.body,
              payload: n.chatId);
      if (!done) success = false;
    }
    _lastNudgeSig = success ? sig : null;
  }
}

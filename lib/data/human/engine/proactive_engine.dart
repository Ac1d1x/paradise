import 'dart:async';
import 'dart:math' show max;

import '../../conversation/reply_run.dart';
import '../../models.dart';
import '../hub.dart';
import '../notifications.dart';
import 'proactive_queue.dart';

/// The single proactive heartbeat for the whole app.
///
/// Handles reminders, greetings, icebreakers, and persona clingy check-ins
/// through one queue, one gate (DND / quiet hours / consecutive cap), and the
/// single reply pipeline.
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
  final Future<bool> Function(Chat chat, ScheduledTask task) reply;

  Future<void> tick() async {
    final hh = hub();
    if (hh == null || hh.ticking) return;
    hh.ticking = true;
    try {
      var now = nowMs();
      var tasksChanged = false;

      for (final c in chats()) {
        if (c.muted) continue;
        _syncFromMsgs(c);
        final added = hh.scheduler.autoTasks(
          chatId: c.id,
          s: c.human,
          cfg: hh.settings,
          now: now,
          persona: c.persona,
        );
        if (added.isNotEmpty) tasksChanged = true;
      }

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
          task.status = TaskStatus.skipped;
          task.note = 'chat is muted';
          tasksChanged = true;
          continue;
        }
        now = nowMs();
        final gate = hh.scheduler.gate(
          task,
          c.human,
          hh.settings,
          now,
          maxConsecutive: c.persona.clingyCap ? c.persona.clingyMax : null,
        );
        hh.logGate(
            '${c.persona.name} ${task.id} [${proactiveWire(task.type)}] -> ${gate.verdict.name}: ${gate.reason}');
        if (gate.verdict == Verdict.skip) {
          task.status = TaskStatus.skipped;
          task.note = gate.reason;
          tasksChanged = true;
        } else if (gate.verdict == Verdict.defer) {
          task.fireAt = max(gate.until, now + 60000);
          task.note = 'deferred: ${gate.reason}';
          tasksChanged = true;
        } else {
          await _fire(task, c);
          tasksChanged = true;
        }
      }

      hh.scheduler.trim();
      if (tasksChanged) {
        hh.changed(tasks: true);
      }
      unawaited(syncNudges());
    } finally {
      hh.ticking = false;
    }
  }

  /// Keeps silence & consecutive-proactive markers grounded in the real
  /// transcript so a chat whose messages were added in plain mode or reloaded
  /// without counters still obeys clingy intervals and caps.
  void _syncFromMsgs(Chat c) {
    if (c.msgs.isEmpty) return;
    final st = c.human;
    var lastUser = st.lastUserAt;
    var lastAi = st.lastAiAt;
    var trailingAi = 0;
    var countingTrailing = true;
    for (final m in c.msgs.reversed) {
      if (m.service) continue;
      if (m.out) {
        if (m.time > lastUser) lastUser = m.time;
        countingTrailing = false;
        break;
      }
      if (m.time > lastAi) lastAi = m.time;
      if (countingTrailing) trailingAi++;
    }
    st.lastUserAt = lastUser;
    st.lastAiAt = lastAi;
    if (trailingAi > st.consecutiveProactive) {
      st.consecutiveProactive = trailingAi;
    }
  }

  Future<void> _fire(ScheduledTask task, Chat c) async {
    final hh = hub()!;
    task.status = TaskStatus.firing;
    unawaited(Notifier.instance.cancel('task_${task.id}'));
    final ok = await reply(c, task);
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
    hh.changed(tasks: true);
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
    await tick();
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

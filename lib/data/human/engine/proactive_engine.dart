import 'dart:async';
import 'dart:math' show max;

import '../../ai/content.dart' show TextPart;
import '../../ai/conversation_model.dart';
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
    required this.modelFor,
    required this.history,
    required this.systemPrompt,
    required this.nextId,
    required this.save,
    required this.reply,
    required this.openChatId,
  });

  final HumanHub? Function() hub;
  final Iterable<Chat> Function() chats;
  final Chat? Function() latestChat;
  final Map<String, ConversationRun> activeRuns;
  final int Function() nowMs;
  final ConversationModel? Function(Chat, {bool trackServing}) modelFor;
  final Future<List<ChatTurn>> Function(Chat) history;
  final String Function(Chat) systemPrompt;
  final String Function() nextId;
  final void Function() save;
  final Future<bool> Function(Chat, {ScheduledTask? task}) reply;
  final String? Function() openChatId;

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
    final model = modelFor(c, trackServing: false);
    if (model == null || model.unavailableReason() != null) return;
    final run = ConversationRun();
    activeRuns[c.id] = run;
    c.human.noteAi(nowMs(), proactive: true);
    c.typing = true;
    c.touch();
    final buffer = StringBuffer();
    try {
      final turns = <ChatTurn>[
        ...await history(c),
        ChatTurn('user', [
          TextPart(
              '[The user has been quiet for about ${p.clingySilentMin} minutes. You miss them. Send one short, natural check-in in your own tone. Do not mention this note.]'),
        ]),
      ];
      await model.runPass(
        system: systemPrompt(c),
        messages: turns,
        cancel: run.token,
        onText: (delta) {
          if (!run.cancelled) buffer.write(delta);
        },
      );
      final text = buffer.toString().trim();
      if (!run.cancelled && text.isNotEmpty) {
        c.msgs.add(Msg(id: nextId(), out: false, text: text, time: nowMs()));
        if (openChatId() != c.id) c.unread++;
        if (notify) {
          unawaited(
              Notifier.instance.show('clingy_${c.id}', c.persona.name, text));
        }
      }
    } catch (_) {
      // Silence is the right failure mode for a nudge.
    } finally {
      if (identical(activeRuns[c.id], run)) {
        activeRuns.remove(c.id);
        c.typing = false;
        c.touch();
      }
      save();
    }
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

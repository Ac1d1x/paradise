import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:http/http.dart' as http;

import '../../ai/content.dart' show ChatTurn, TextPart;
import '../../ai/conversation_model.dart';
import '../../conversation/reply_run.dart';
import '../../models.dart';
import '../hub.dart';
import '../human_models.dart';
import '../notifications.dart';
import '../scheduler.dart';
import 'human_pacing.dart';

/// The proactive half of the companion engine: heartbeat, due gates, the
/// standalone clingy switch and the headless WorkManager entry points.
///
/// It is composed by [CompanionEngine] and handed callbacks instead of
/// importing the engine, so it can be reasoned about without the reply loop.
class HumanSchedulerRunner {
  HumanSchedulerRunner({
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

  bool get _humanOn => hub()?.settings.enabled ?? false;

  /// Foreground and background heartbeat. Creates automatic tasks, applies the
  /// gate to the due ones and lets the assistant write the messages.
  Future<void> humanTick() async {
    final hh = hub();
    if (hh == null) {
      _clingyTick();
      return;
    }
    if (hh.ticking) return;
    if (!hh.settings.enabled) {
      // the humanize pipeline is off, but persona clinginess is a standalone
      // switch and still owes the chat its check-ins
      _clingyTick();
      return;
    }
    hh.ticking = true;
    try {
      final hs = hh.settings;
      var now = nowMs();
      hh.memory.decay(now: now);
      for (final c in chats()) {
        c.human.tick(now);
        hh.scheduler.autoTasks(
            chatId: c.id, s: c.human, cfg: hs, now: now, persona: c.persona);
      }
      // todos that came due become reminder tasks on the most recent chat
      final due = hh.memory.dueReminders(now);
      final recent = due.isEmpty ? null : latestChat();
      if (recent != null) {
        for (final m in due) {
          m.reminded = true;
          hh.scheduler.schedule(
              chatId: recent.id,
              delayMs: 0,
              prompt: 'Reminder due: ${m.content}',
              type: ProactiveType.reminder,
              urgent: true,
              now: now);
        }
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
        final rng = HumanRandom.forTurn(hs, c.id, c.human.turn + 31);
        final g = hh.scheduler.gate(task, c.human, hs, now, rng,
            maxConsecutive:
                c.persona.clingyCap ? c.persona.clingyMax : null);
        hh.logGate(
            '${c.persona.name} ${task.id} [${proactiveWire(task.type)}] -> ${g.verdict.name}: ${g.reason}');
        if (g.verdict == Verdict.skip) {
          task.status = TaskStatus.skipped;
          task.note = g.reason;
        } else if (g.verdict == Verdict.defer) {
          task.fireAt = max(g.until, now + 60000);
          task.note = 'deferred: ${g.reason}';
        } else {
          await _fireTask(task, c);
        }
      }
      hh.scheduler.trim();
      hh.changed();
      unawaited(syncNudges());
    } finally {
      hh.ticking = false;
    }
  }

  Future<void> _fireTask(ScheduledTask task, Chat c) async {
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

  // ------------------------------------------------------- standalone clingy

  /// Persona clinginess without the humanize pipeline: the heartbeat reaches
  /// here whenever the global humanize switch is off.
  void _clingyTick() {
    if (_humanOn) return;
    final now = nowMs();
    for (final c in chats()) {
      final p = c.persona;
      if (!_clingyDue(c, p, now)) continue;
      unawaited(_clingyFire(c, p));
    }
  }

  bool _clingyDue(Chat c, Persona p, int now) {
    if (!p.clingy || p.clingySilentMin <= 0) return false;
    if (c.muted || activeRuns.containsKey(c.id)) return false;
    if (c.msgs.isEmpty) return false;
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

  /// The headless half of the standalone clingy switch.
  Future<void> runClingyHeadless() async {
    final now = nowMs();
    for (final c in chats()) {
      if (!_clingyDue(c, c.persona, now)) continue;
      await _clingyFire(c, c.persona, notify: true);
    }
  }

  Future<void> _clingyFire(Chat c, Persona p, {bool notify = false}) async {
    final model = modelFor(c, trackServing: false);
    if (model == null || model.unavailableReason() != null) return;
    final run = ConversationRun();
    activeRuns[c.id] = run;
    // mark before the request so a slow model cannot retrigger on the next tick
    c.human.noteAi(nowMs(), proactive: true);
    c.typing = true;
    c.touch();
    final buf = StringBuffer();
    try {
      final turns = <ChatTurn>[
        ...await history(c),
        ChatTurn('user', [
          TextPart(
              '[The user has been quiet for about ${p.clingySilentMin} minutes. You miss them. Send one short, natural message to check in, in your own tone. Do not nag and do not mention this note.]'),
        ]),
      ];
      if (run.cancelled) return;
      await model.runPass(
        system: systemPrompt(c),
        messages: turns,
        cancel: run.token,
        onText: (delta) {
          if (!run.cancelled) buf.write(delta);
        },
      );
      if (run.cancelled) return;
      final text = buf.toString().trim();
      if (text.isNotEmpty) {
        c.msgs.add(Msg(id: nextId(), out: false, text: text, time: nowMs()));
        if (openChatId() != c.id) c.unread++;
        if (notify) {
          unawaited(Notifier.instance.show('clingy_${c.id}', c.persona.name, text));
        }
      }
    } catch (_) {
      // silence is the right failure mode for a nudge
    } finally {
      if (identical(activeRuns[c.id], run)) {
        activeRuns.remove(c.id);
        c.typing = false;
        c.touch();
      }
      save();
    }
  }

  /// Debug panel button: run a task right now, ignoring time and gate.
  Future<void> triggerTaskNow(String id) async {
    final hh = hub();
    final task = hh?.scheduler.byId(id);
    if (hh == null || task == null || !task.open) return;
    final c = chats().where((e) => e.id == task.chatId).firstOrNull;
    if (c == null || activeRuns.containsKey(c.id)) return;
    hh.logGate('manual trigger of ${task.id}');
    await _fireTask(task, c);
  }

  /// WorkManager entry: runs everything that is due without a UI.
  Future<void> runDueHeadless() async {
    await Notifier.instance.init();
    final hh = hub();
    if (hh == null) {
      await runClingyHeadless();
      return;
    }
    hh.onNotify =
        (chatId, msgId, title, body) => unawaited(Notifier.instance.show(msgId, title, body));
    hh.onCancelNotify =
        (msgId) => unawaited(Notifier.instance.cancel(msgId));
    if (hh.settings.enabled) {
      await humanTick();
    } else {
      await runClingyHeadless();
    }
    await syncNudges();
  }

  /// Keeps one OS alarm per open task, so a killed app still nudges the user.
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
            'tap to open the chat');
      } else if (t.status != TaskStatus.firing) {
        await Notifier.instance.cancel(key);
      }
    }
    await syncServer();
  }

  /// Server side fallback: mirror the queue to the backend and ask it which
  /// tasks it considers due, a device that was asleep catches up that way.
  Future<void> syncServer() async {
    final hh = hub();
    final url = hh?.settings.serverUrl.trim() ?? '';
    if (hh == null || url.isEmpty) return;
    try {
      final base = url.replaceAll(RegExp(r'/+$'), '');
      final body = jsonEncode({
        'deviceId': hh.settings.deviceId,
        'tasks': [
          for (final t in hh.scheduler.tasks
              .where((t) => t.open || t.status == TaskStatus.done))
            {
              'id': t.id,
              'chatId': t.chatId,
              'fireAt': t.fireAt,
              'title':
                  chats().where((e) => e.id == t.chatId).firstOrNull?.persona.name ??
                      'Message',
              'status': t.open ? 'pending' : 'done',
            },
        ],
      });
      await _httpPost('$base/api/schedule/sync', body);
      final res = await _httpGet(
          '$base/api/schedule/due?deviceId=${Uri.encodeComponent(hh.settings.deviceId)}');
      final j = jsonDecode(res);
      for (final e in (j['due'] as List? ?? const [])) {
        final t = hh.scheduler.byId('${(e as Map)['id']}');
        if (t != null && t.status == TaskStatus.pending && t.fireAt > nowMs()) {
          t.fireAt = nowMs();
        }
      }
    } catch (_) {
      // the server is only a fallback, a failure must stay invisible
    }
  }

  Future<String> _httpGet(String url) async =>
      (await http.get(Uri.parse(url)).timeout(const Duration(seconds: 15))).body;

  Future<void> _httpPost(String url, String body) async {
    await http
        .post(Uri.parse(url),
            headers: {'Content-Type': 'application/json'}, body: body)
        .timeout(const Duration(seconds: 15));
  }
}

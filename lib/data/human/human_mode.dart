import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart' show HapticFeedback;

import '../ai/content.dart' show TextPart;
import '../ai/conversation_model.dart' show ChatTurn;
import '../conversation/reply_run.dart';
import '../conversation/reply_tool.dart';
import '../models.dart';
import 'engine/bubble_splitter.dart';
import 'engine/human_engine_prompt.dart';
import 'engine/human_live_context.dart';
import 'engine/human_pacing.dart';
import 'engine/human_reply_sink.dart';
import 'engine/human_run_state.dart';
import 'engine/proactive_queue.dart';
import 'hub.dart';
import 'human_models.dart';
import 'tools/companion_schedule_tools.dart';

/// Thin presentation and companion plugin for the single shared reply pipeline.
///
/// Owns humanized message formatting, bubble splitting/pacing, zero-roundtrip
/// inline stickers & quotes, external memory prompt injection, and the `remind`
/// tool.
class HumanModePlugin {
  HumanModePlugin({
    required this.hub,
    required this.nowMs,
    required this.nextId,
    required this.openChatId,
    required this.hapticsEnabled,
    required this.advance,
    required this.service,
    required this.describe,
  });

  final HumanHub? Function() hub;
  final int Function() nowMs;
  final String Function() nextId;
  final String? Function() openChatId;
  final bool Function() hapticsEnabled;
  final void Function(Chat chat, int from, int to) advance;
  final void Function(Chat chat, String text) service;
  final String Function(Msg message) describe;

  bool _foreground = true;

  bool get enabled => hub()?.settings.enabled ?? false;
  int get _nowMs => nowMs();

  void setForeground(bool value) {
    _foreground = value;
  }

  void onUser(Chat c) {
    final hh = hub();
    if (hh == null) return;
    final now = _nowMs;
    c.human.noteUser(now);
    final parked = hh.scheduler.suspendForChat(c.id);
    if (parked > 0) {
      hh.logGate('${c.persona.name}: $parked pending task(s) parked on user reply');
      hh.changed(tasks: true);
    }
  }

  String describeMessage(Msg m, {bool hasAnyTools = true}) =>
      formatHistoryLine(m, describe, hasAnyTools: hasAnyTools);

  static String shortId(String id) =>
      id.length <= 6 ? id : id.substring(id.length - 6);

  Msg? findMsg(Chat c, String query) {
    final q = query.trim().replaceFirst(RegExp(r'^#'), '');
    if (q.isEmpty) return null;
    for (final m in c.msgs.reversed) {
      if (m.id == q || m.id.endsWith(q)) return m;
    }
    return null;
  }

  String formatHistoryLine(
    Msg m,
    String Function(Msg) describe, {
    required bool hasAnyTools,
  }) {
    var body = m.recalled
        ? '(you recalled this message${m.recalledText.isEmpty ? '' : ': ${m.recalledText}'})'
        : describe(m);
    if (m.edited) body += ' (edited)';
    if (m.pinned) body += ' (pinned)';
    if (m.reply != null) body = '(replying to #${shortId(m.reply!)}) $body';
    // Always include short id when human mode is active so inline `[reply:id]`
    // works even with zero tools mounted.
    return '[m:${shortId(m.id)} ${hm(m.time)}] $body';
  }

  Msg say(
    Chat c,
    String text, {
    MsgKind kind = MsgKind.text,
    Map<String, dynamic>? data,
    String? reply,
    bool proactive = false,
  }) {
    final m = Msg(
      id: nextId(),
      out: false,
      text: text,
      time: _nowMs,
      reply: reply,
      kind: kind,
      data: data,
      proactive: proactive,
    );
    c.msgs.add(m);
    c.human.noteAi(m.time, proactive: proactive);
    final seen = openChatId() == c.id && _foreground;
    if (seen) {
      m.data['seen'] = true;
      advance(c, St.sent, St.read);
    } else {
      c.unread++;
      hub()?.onNotify?.call(c.id, m.id, c.persona.name, m.preview);
    }
    if (hapticsEnabled() && seen) {
      try {
        HapticFeedback.lightImpact();
      } catch (_) {}
    }
    c.typing = false;
    c.touch();
    return m;
  }

  ({HumanReplySink sink, HumanRunState env, StatusKind restoreStatus})
      createSink(
    Chat c,
    ConversationRun run, {
    required bool proactive,
  }) {
    final hh = hub()!;
    final hs = hh.settings;
    final st = c.human;
    final rng = HumanRandom();
    final splitter = BubbleSplitter(
      enabled: hs.splitBubbles,
      autoSplitChars: max(100, rng.jitter(140, hs.jitter)),
    );
    final restore =
        st.status == StatusKind.typing ? StatusKind.online : st.status;
    c.typing = false;

    late final HumanReplySink sink;
    final env = HumanRunState(
      chat: c,
      run: run,
      rng: rng,
      proactive: proactive,
      flush: () => sink.flushBeforeTools(),
    )..nextAt = _nowMs + rng.jitter(hs.replyDelayMs, hs.jitter);

    sink = HumanReplySink(
      chat: c,
      run: run,
      settings: hs,
      state: st,
      rng: rng,
      splitter: splitter,
      env: env,
      proactive: proactive,
      restoreStatus: restore,
      say: (text, {kind = MsgKind.text, data, reply, proactive = false}) =>
          say(c, text,
              kind: kind, data: data, reply: reply, proactive: proactive),
      advance: (from, to) => advance(c, from, to),
      service: (text) => service(c, text),
      sleep: (ms) => humanSleep(run, ms),
      noteInterrupted: (note) {
        final previous = hh.interruptNotes[c.id];
        hh.interruptNotes[c.id] = [
          if (previous != null && previous.isNotEmpty) previous,
          note,
        ].join(' | ');
      },
      pickSticker: (query, r) {
        final lib = hh.stickers;
        final picked = lib.byId(query) ?? lib.pick(query, rng: r);
        if (picked != null) {
          lib.markUsed(picked.id);
          hh.changed(stickers: true);
        }
        return picked;
      },
      resolveReply: (shortId) => findMsg(c, shortId)?.id,
    );
    return (sink: sink, env: env, restoreStatus: restore);
  }

  Future<Msg?> sendPaced(
    Chat c,
    HumanRunState env,
    String text, {
    MsgKind kind = MsgKind.text,
    Map<String, dynamic>? data,
    String? reply,
  }) async {
    final hs = hub()!.settings;
    await env.flush();
    if (env.run.cancelled) return null;
    final wait = env.nextAt - _nowMs;
    if (wait > 0) await humanSleep(env.run, wait);
    if (env.run.cancelled) return null;
    final m = say(
      c,
      text,
      kind: kind,
      data: data,
      reply: reply ?? env.quote,
      proactive: env.proactive,
    );
    env.quote = null;
    env.toolMsgs++;
    env.nextAt = _nowMs + env.rng.jitter(350, hs.jitter);
    return m;
  }

  List<HTool> buildTools(Chat c) {
    final hh = hub();
    if (hh == null) return const [];
    return companionRemindTools(chat: c, hub: hh, nowMs: nowMs);
  }

  String staticEnginePrompt(String chatId, {required bool hasTools}) =>
      humanEngineStaticPrompt(hub()!, chatId: chatId, hasTools: hasTools);

  List<ChatTurn> decorateTurns(
    Chat c,
    List<ChatTurn> turns, {
    ScheduledTask? task,
    required bool humanToolsEnabled,
    required bool hasAnyTools,
  }) {
    final hh = hub();
    if (hh == null) return turns;
    final liveContext = HumanLiveContext(hub: hh, nowMs: () => _nowMs);
    final live = liveContext.build(
      c,
      task: task,
      remindEnabled: humanToolsEnabled && hh.settings.proactive,
      hasAnyTools: hasAnyTools,
    );
    final event = task == null
        ? null
        : const ChatTurn('user', [
            TextPart('[system event: proactive turn]', ephemeral: true),
          ]);
    return liveContext.attachLive(turns, live, event);
  }

  /// Plain-mode turn decoration: injects compact current clock (and proactive
  /// event when triggered) so the model always knows the date/time without a
  /// `get_time` tool round-trip.
  List<ChatTurn> decoratePlainTurns(
    List<ChatTurn> turns, {
    ScheduledTask? task,
  }) {
    final withClock = attachPlainClock(turns, _nowMs);
    if (task == null) return withClock;
    return [
      ...withClock,
      ChatTurn('user', [
        TextPart(
          '[system event: proactive turn]\n${templateFor(task.type)}\n${task.prompt}',
          ephemeral: true,
        ),
      ]),
    ];
  }

  void settleAfterReply(
    Chat c, {
    required bool cancelled,
    required StatusKind? restoreStatus,
    ScheduledTask? task,
    required String? failure,
    required int delivered,
    required int toolRuns,
  }) {
    final hh = hub();
    if (restoreStatus != null && c.human.status == StatusKind.typing) {
      c.human.status = restoreStatus;
    }
    if (hh != null && !cancelled && task == null) {
      final n = hh.scheduler.settleSuspended(c.id);
      if (n > 0) {
        hh.logGate(
            '${c.persona.name}: $n parked task(s) dropped after the reply');
        hh.changed(tasks: true);
      }
    }
    if (task != null) {
      task.note = failure ??
          (delivered == 0 && toolRuns == 0
              ? 'the assistant chose to stay silent'
              : 'sent $delivered bubble(s)');
    }
  }
}

import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart' show HapticFeedback;

import '../ai/compaction_types.dart' show Compaction;
import '../ai/content.dart' show TextPart;
import '../ai/conversation_model.dart' show ChatTurn;
import '../conversation/conversation_history.dart' show numberedUserMessage;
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
    required this.voiceBubbles,
    required this.nowMs,
    required this.nextId,
    required this.openChatId,
    required this.hapticsEnabled,
    required this.append,
    required this.service,
    required this.checkpointOf,
  });

  final HumanHub? Function() hub;
  final bool Function() voiceBubbles;
  final int Function() nowMs;
  final String Function() nextId;
  final String? Function() openChatId;
  final bool Function() hapticsEnabled;
  final void Function(Chat, Msg) append;
  final void Function(Chat chat, String text) service;
  final Compaction? Function(String chatId) checkpointOf;

  bool _foreground = true;

  bool isViewing(Chat chat) => _foreground && openChatId() == chat.id;

  bool get enabled => hub()?.settings.promptEnabled ?? false;
  int get _nowMs => nowMs();

  void setForeground(bool value) {
    _foreground = value;
  }

  void onUser(Chat c) {
    if (hub() == null) return;
    c.human.noteUser(_nowMs);
  }

  static String shortId(String id) =>
      id.length <= 6 ? id : id.substring(id.length - 6);

  Msg? findMsg(Chat c, String query) {
    final q = query.trim().replaceFirst(RegExp(r'^#'), '');
    if (q.isEmpty) return null;
    final number = int.tryParse(q);
    if (number != null && number > 0 && q == number.toString()) {
      final target = numberedUserMessage(c.msgs, checkpointOf(c.id), number);
      if (target != null) return target;
    }
    Msg? suffix;
    for (final m in c.msgs.reversed) {
      if (m.id == q) return m;
      if (m.id.endsWith(q)) suffix ??= m;
    }
    return suffix;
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
    append(c, m);
    c.human.noteAi(m.time);
    final seen = isViewing(c);
    if (seen) {
      m.data['seen'] = true;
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
    final bubbleGroup = nextId();
    final env = HumanRunState(
      chat: c,
      run: run,
      rng: rng,
      proactive: proactive,
      flush: () => sink.flushBeforeTools(),
    )..nextAt = _nowMs + rng.jitter(hs.replyDelayMs, hs.jitter);

    sink = HumanReplySink(
      voiceBubbles: voiceBubbles,
      chat: c,
      run: run,
      settings: hs,
      state: st,
      rng: rng,
      splitter: splitter,
      env: env,
      proactive: proactive,
      restoreStatus: restore,
      say: (text, {kind = MsgKind.text, data, reply, proactive = false}) => say(
          c, text,
          kind: kind,
          data: kind == MsgKind.text
              ? {...?data, 'bubbleGroup': bubbleGroup}
              : data,
          reply: reply,
          proactive: proactive),
      service: (text) => service(c, text),
      nowMs: nowMs,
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
    if (env.run.interrupted) return null;
    final wait = env.nextAt - _nowMs;
    if (wait > 0) await humanSleep(env.run, wait);
    if (env.run.interrupted) return null;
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

  String staticEnginePrompt(String chatId) {
    final settings = hub()!.settings;
    return humanEngineStaticPrompt(
      hub()!,
      chatId: chatId,
      voiceBubbles: voiceBubbles(),
      promptEnabled: settings.promptEnabled,
      splitEngineEnabled: settings.splitEngineEnabled,
    );
  }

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
    if (restoreStatus != null && c.human.status == StatusKind.typing) {
      c.human.status = restoreStatus;
    }
    if (task != null) {
      task.note = failure ??
          (delivered == 0 && toolRuns == 0
              ? 'the assistant chose to stay silent'
              : 'sent $delivered bubble(s)');
    }
  }
}

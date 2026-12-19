import 'dart:async';

import '../../l10n/x.dart';
import 'reply_output.dart';
import '../models.dart';
import '../settings/store_settings.dart';
import 'chat_host.dart';
import 'chat_persistence.dart';
import 'conversation_context.dart';
import 'reply_pipeline.dart';
import 'reply_run.dart';
import 'trace_store.dart';

/// Owns the single unified reply pipeline lifecycle (streaming, humanized
/// bubbles, proactive wakes, steering, inbound debounce, and tool tracing).
class ReplyRunner {
  ReplyRunner({
    required this.settings,
    required this.traces,
    required this.host,
    required this.context,
    required this.persistence,
    required List<Chat> Function() chats,
    required this.nextId,
  }) : _chats = chats;

  final StoreSettings settings;
  final TraceStore traces;
  final ChatRuntimeHost host;
  final ConversationContext context;
  final ChatPersistence persistence;
  final List<Chat> Function() _chats;
  final String Function() nextId;

  final Map<String, ConversationRun> runs = {};
  final Map<String, Timer> _replyTimers = {};

  int get _nowMs => DateTime.now().millisecondsSinceEpoch;

  bool closing = false;
  final blocked = <String>{};
  final _inFlight = <String, Set<Future<ReplyOutcome>>>{};

  bool accepts(Chat chat) =>
      !closing && !blocked.contains(chat.id) && _chats().contains(chat);

  Future<void> stopAndDrain(Set<String> ids) async {
    blocked.addAll(ids);
    for (final chat
        in _chats().where((chat) => ids.contains(chat.id)).toList()) {
      context.invalidateStaged(chat.id);
      stop(chat);
    }
    await Future.wait([for (final id in ids) ...?_inFlight[id]]);
  }

  bool busy(Chat c) => runs.containsKey(c.id);

  /// Cancels any active generation on [c], recording interrupted draft text if
  /// the active sink installed an interrupt hook.
  void interruptRun(Chat c) {
    if (!_chats().contains(c)) return;
    final run = runs[c.id];
    if (run == null) {
      traces.cancelForChat(c.id);
      return;
    }
    if (run.cancelled) return;
    try {
      run.onInterrupt?.call();
    } finally {
      run.token.cancel();
      if (identical(runs[c.id], run)) {
        if (run.finish case final finish?) {
          finish();
        } else {
          runs.remove(c.id);
          run.settle(c, success: false);
          c.typing = false;
          c.touch();
        }
      }
    }
  }

  void stop(Chat c) {
    if (!_chats().contains(c)) return;
    final timer = _replyTimers.remove(c.id);
    if (timer != null) {
      timer.cancel();
      for (final msg in c.msgs) {
        if (msg.out && msg.state == St.sending) msg.state = St.failed;
      }
      c.touch();
      persistence.saveNow();
    }
    interruptRun(c);
  }

  void cancelTimers() {
    for (final timer in _replyTimers.values) {
      timer.cancel();
    }
    _replyTimers.clear();
  }

  void service(Chat c, String text) {
    persistence.appendMsg(
      c,
      Msg(
        id: nextId(),
        out: false,
        text: text,
        time: _nowMs,
        service: true,
      ),
    );
    c.touch();
  }

  /// Humanized chats collect rapid-fire user messages before asking the model once.
  void replyAfterInbound(Chat chat, String anchorId) {
    _replyTimers.remove(chat.id)?.cancel();
    final wait = host.humanOn ? host.humanInboundDebounceMs : 0;
    if (wait <= 0) {
      unawaited(replyTo(chat, recallAnchorId: anchorId));
      return;
    }
    _replyTimers[chat.id] = Timer(Duration(milliseconds: wait), () {
      _replyTimers.remove(chat.id);
      unawaited(replyTo(chat, recallAnchorId: anchorId));
    });
  }

  /// The single unified reply pipeline for the entire app (plain streaming,
  /// humanized paced bubbles, and proactive wakes).
  Future<ReplyOutcome> replyTo(Chat chat,
      {Object? trigger, String? recallAnchorId, void Function()? onClaim}) {
    if (!accepts(chat) ||
        busy(chat) ||
        (trigger != null && _replyTimers.containsKey(chat.id))) {
      return Future.value(ReplyOutcome.busy);
    }
    _replyTimers.remove(chat.id)?.cancel();
    final jobs = _inFlight.putIfAbsent(chat.id, () => {});
    final job = _reply(chat, trigger, recallAnchorId, onClaim);
    jobs.add(job);
    return job.whenComplete(() {
      jobs.remove(job);
      if (jobs.isEmpty) _inFlight.remove(chat.id);
    });
  }

  Future<ReplyOutcome> _reply(Chat chat, Object? trigger,
      String? recallAnchorId, void Function()? onClaim) async {
    final run = ConversationRun();
    final output =
        ReplyOutput(chat, run, settings, traces, host, persistence, nextId);
    ReplySession? started;
    var delivered = 0;
    String? failure;
    bool owns() => identical(runs[chat.id], run);
    void finish() {
      if (!owns()) return;
      run.finish = null;
      run.onInterrupt = null;
      final session = started;
      delivered =
          (session?.sink.deliveredOutputCount ?? 0) + run.deliveredCards;
      try {
        output.close();
        traces.endThinking(chat);
        chat.typing = false;
        run.settle(chat, success: failure == null && !run.cancelled);
        session?.finish(
            cancelled: run.cancelled, failure: failure, delivered: delivered);
        host.closeWorkspaceSessions(chat.id);
      } finally {
        if (owns()) runs.remove(chat.id);
        chat.touch();
        persistence.saveNow();
      }
    }

    run.finish = finish;
    runs[chat.id] = run;
    try {
      final model = context.modelFor(chat);
      final unavailable = model == null
          ? L10n.current.aiSummaryNoNodes
          : model.unavailableReason();
      if (unavailable == null && model != null) onClaim?.call();
      if (trigger == null) {
        run.accepted.addAll(chat.msgs
            .where((m) => m.out && m.state == St.sending)
            .map((m) => m.id));
      }
      if (unavailable != null || model == null) {
        failure = unavailable ?? L10n.current.aiSummaryNoNodes;
        if (trigger == null) service(chat, failure);
        host.noteTriggerFailure(trigger, failure);
        return ReplyOutcome.failed;
      }
      chat.touch();
      if (run.cancelled || !owns()) return ReplyOutcome.cancelled;
      final session = started = host.beginReplySession(chat, run,
          trigger: trigger, appendPlain: output.append, service: (text) {
        if (owns() && !run.cancelled && trigger == null) service(chat, text);
      });
      if (run.cancelled) return ReplyOutcome.cancelled;
      final caps = await session.assembleCapabilities();
      if (run.cancelled) {
        await session.sink.abort();
        return ReplyOutcome.cancelled;
      }
      final world = context.worldContextFor(chat);
      final base = context.systemPrompt(chat, snapshot: world);
      final system =
          caps.staticPrompt.isEmpty ? base : '$base\n\n${caps.staticPrompt}';
      var prepared = await context.prepareHistory(
        chat,
        system,
        snapshot: world,
        cancel: run.token,
      );
      if (run.cancelled) return ReplyOutcome.cancelled;
      final recalled = await context.prepareRecall(
        chat,
        anchorId: trigger == null && run.steeringQueue.isEmpty
            ? recallAnchorId
            : null,
        world: world,
        visibleMessageIds: prepared.turns
            .map((turn) => turn.sourceId)
            .whereType<String>()
            .toSet(),
      );
      if (run.cancelled) return ReplyOutcome.cancelled;
      if (recalled) {
        final turns =
            context.applyRecall(chat, system, prepared.turns, recallAnchorId!);
        prepared = (turns: turns, compacted: prepared.compacted);
      }
      final turns = session.decorateTurns(
        prepared.turns,
        hasAnyTools: caps.tools.isNotEmpty,
      );
      final loop = await runReplyPipeline(
        run: run,
        model: model,
        maxPass: caps.tools.isEmpty ? 1 : 0,
        system: system,
        turns: turns,
        tools: caps.tools,
        sink: session.sink,
        compact: (node) async {
          if (run.cancelled) return null;
          final rebuilt = await context.compact(
            chat,
            node,
            system: system,
            snapshot: world,
            cancel: run.token,
          );
          if (rebuilt == null || run.cancelled) return null;
          return session.decorateTurns(
            rebuilt,
            hasAnyTools: caps.tools.isNotEmpty,
          );
        },
        executeTool: output.execute,
        endReasoning: () async {
          if (owns()) traces.endThinking(chat);
        },
        onReasoning: settings.showThinkingFor(chat)
            ? (delta) {
                if (!run.cancelled) traces.traceThinking(chat, delta);
              }
            : null,
        contextWindowTokens: context.contextWindowFor(chat),
        pollSteering: () async => owns() ? run.takeSteering() : null,
      );
      failure = loop?.failure ?? (loop == null ? 'reply failed' : null);
    } catch (error) {
      if (!run.cancelled) {
        failure = '$error';
        host.noteTriggerFailure(trigger, failure);
        await started?.sink.onFatalFailure(failure);
      }
    } finally {
      finish();
    }
    if (run.cancelled || (trigger != null && run.redirected)) {
      return ReplyOutcome.cancelled;
    }
    if (failure != null) return ReplyOutcome.failed;
    return delivered > 0 ? ReplyOutcome.delivered : ReplyOutcome.silent;
  }
}

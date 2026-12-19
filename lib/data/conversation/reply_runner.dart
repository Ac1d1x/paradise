import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../../l10n/x.dart';
import '../ai/content.dart';
import '../models.dart';
import '../settings/store_settings.dart';
import 'chat_host.dart';
import 'chat_persistence.dart';
import 'conversation_context.dart';
import 'reply_pipeline.dart';
import 'reply_run.dart';
import 'reply_tool.dart';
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
  final _inFlight = <String, Set<Future<bool>>>{};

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
    traces.cancelForChat(_chats(), c.id);
    final run = runs[c.id];
    if (run == null) return;
    run.onInterrupt?.call();
    run.onInterrupt = null;
    host.closeWorkspaceSessions(c.id);
    run.token.cancel();
    advance(c, St.sending, St.failed);
    if (!identical(runs[c.id], run)) return;
    traces.endThinking(c);
    runs.remove(c.id);
    c.typing = false;
    c.touch();
  }

  void stop(Chat c) {
    _replyTimers.remove(c.id)?.cancel();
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

  void advance(Chat c, int from, int to) {
    var any = false;
    for (var i = 0; i < c.msgs.length; i++) {
      final m = c.msgs[i];
      if (m.out && m.state == from) {
        m.state = to;
        any = true;
      }
    }
    if (any) c.touch();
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
  Future<bool> replyTo(Chat chat, {Object? trigger, String? recallAnchorId}) {
    if (!accepts(chat)) return Future.value(false);
    final jobs = _inFlight.putIfAbsent(chat.id, () => {});
    final job = _reply(chat, trigger: trigger, recallAnchorId: recallAnchorId);
    jobs.add(job);
    return job.whenComplete(() {
      jobs.remove(job);
      if (jobs.isEmpty) _inFlight.remove(chat.id);
    });
  }

  Future<bool> _reply(Chat chat,
      {Object? trigger, String? recallAnchorId}) async {
    if (busy(chat)) return false;
    final model = context.modelFor(chat);
    final unavailable = model == null
        ? L10n.current.aiSummaryNoNodes
        : model.unavailableReason();
    if (unavailable != null || model == null) {
      advance(chat, St.sending, St.failed);
      final reason = unavailable ?? L10n.current.aiSummaryNoNodes;
      if (trigger == null) service(chat, reason);
      host.noteTriggerFailure(trigger, reason);
      return false;
    }

    final run = ConversationRun();
    runs[chat.id] = run;
    chat.touch();

    Msg? streamingMessage;
    final session = host.beginReplySession(
      chat,
      run,
      trigger: trigger,
      appendPlain: (text, {required streaming, kind = MsgKind.text, data}) {
        final message = _appendReply(chat, text,
            streaming: streaming, kind: kind, data: data);
        if (streaming) streamingMessage = message;
        return message;
      },
      service: (text) => service(chat, text),
    );

    var toolRuns = 0;
    String? failure;
    try {
      if (run.cancelled) return false;
      final caps = await session.assembleCapabilities();
      if (run.cancelled) {
        await session.sink.abort();
        return false;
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
      if (recalled) {
        final turns =
            context.applyRecall(chat, system, prepared.turns, recallAnchorId!);
        prepared = (turns: turns, compacted: prepared.compacted);
      }
      if (run.cancelled) {
        await session.sink.abort();
        return false;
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
        executeTool: (call, tool) => executeTool(chat, run, call, tool),
        endReasoning: () async => traces.endThinking(chat),
        onReasoning: settings.showThinkingFor(chat)
            ? (delta) {
                if (!run.cancelled) traces.traceThinking(chat, delta);
              }
            : null,
        contextWindowTokens: context.contextWindowFor(chat),
        pollSteering: () async {
          if (run.steeringQueue.isEmpty) return null;
          final text = run.steeringQueue.join('\n');
          run.steeringQueue.clear();
          return text;
        },
      );
      toolRuns = loop?.toolRuns ?? 0;
      failure = loop?.failure ?? (loop == null ? 'reply failed' : null);
    } catch (error) {
      if (!run.cancelled) {
        failure = '$error';
        await session.sink.onFatalFailure(failure);
      }
    } finally {
      run.onInterrupt = null;
      final delivered = session.sink.deliveredOutputCount;
      final owned = identical(runs[chat.id], run);
      if (streamingMessage case final message?) {
        message.streaming = false;
        persistence.streams.drop(message.id);
      }
      if (owned) {
        traces.endThinking(chat);
        chat.typing = false;
        runs.remove(chat.id);
        host.closeWorkspaceSessions(chat.id);
      }
      if (owned) {
        session.finish(
          cancelled: run.cancelled,
          failure: failure,
          delivered: delivered,
          toolRuns: toolRuns,
        );
        advance(chat, St.sending,
            failure == null && !run.cancelled ? St.read : St.failed);
        chat.touch();
      }
      persistence.saveNow();
    }
    return failure == null && !run.cancelled;
  }

  Future<ToolResultPart> executeTool(
    Chat chat,
    ConversationRun run,
    ToolCallPart call,
    Map<String, HTool> tools,
  ) async {
    final show = settings.showToolCallsFor(chat);
    final server = show ? host.mcpServerFor(chat, call) : '';
    final row = show ? traces.traceTool(chat, call, mcp: server) : null;
    final result =
        await run.withToolRow(row, () => host.invokeTool(call, tools));
    final text = result.result;
    host.logTool(
      '${chat.persona.name}: ${call.name}(${jsonEncode(call.args)}) -> '
      '${text.length > 160 ? '${text.substring(0, 160)}…' : text}',
    );
    if (row != null) {
      traces.endTool(chat, row, result: text, isError: result.isError);
    }
    return result;
  }

  Msg _appendReply(
    Chat chat,
    String text, {
    required bool streaming,
    MsgKind kind = MsgKind.text,
    Map<String, dynamic>? data,
  }) {
    final message = Msg(
      id: nextId(),
      out: false,
      text: text,
      time: _nowMs,
      kind: kind,
      data: data,
      streaming: streaming,
    );
    if (settings.haptics) {
      try {
        HapticFeedback.lightImpact();
      } catch (_) {}
    }
    persistence.appendMsg(chat, message);
    if (settings.openId != chat.id) chat.unread++;
    return message;
  }
}

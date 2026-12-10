import 'dart:math' show max;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../../l10n/errors.dart';
import '../../l10n/x.dart';
import '../ai/content.dart' show TextPart, ToolResultPart;
import '../ai/conversation_model.dart';
import '../ai/segmenter.dart' show typingMs;
import '../conversation/ask_tool.dart' show askQuestionTool;
import '../conversation/capability_assembler.dart';
import '../conversation/fetch_tool.dart';
import '../conversation/mcp_tool.dart' as mcp_tool;
import '../conversation/reply_run.dart';
import '../conversation/reply_tool.dart';
import '../conversation/tool_loop.dart';
import '../models.dart';
import '../world_book/world_store.dart';
import 'engine/br_parser.dart';
import 'engine/human_live_context.dart';
import 'engine/human_pacing.dart';
import 'engine/human_scheduler_runner.dart';
import 'hub.dart';
import 'engine/human_engine_prompt.dart' as engine_prompt;
import 'human_models.dart';
import 'scheduler.dart';
import 'tools/companion_chat_tools.dart';
import 'tools/companion_media_tools.dart';
import 'tools/companion_memory_tools.dart';
import 'tools/companion_schedule_tools.dart';
import 'tools/companion_tool_context.dart';
import 'tools/human_tools_prompt.dart' as tools_prompt;

// One generation = a loop of model passes. Each pass streams text through the
// BrParser, every finished segment is queued for display, and any tool calls
// are executed before the next pass. Timing rules, decided once:
//
//  * the pause asked for by `<i-br_N>` is measured from the moment the previous
//    bubble was SHOWN, not from when the tag was parsed. If the model is slower
//    than the pause, the next bubble simply appears when it is closed.
//  * time spent inside a tool call counts towards the pause, a slow tool
//    therefore never adds a second wait on top.
//  * a pass that ends without a closing tag releases its tail as the last
//    bubble of that pass (the model stopped talking, there is nothing to wait for).
//  * a pass that dies after text arrived releases its tail the same way. Only
//    a user interrupt throws text away, on purpose: there the model is told
//    next turn what was cut. Every other way a bubble can vanish would leave a
//    hole in the history, and a model looking at a hole asks what it just said.
//  * history replay never goes through here: messages are stored already split,
//    so nothing waits when a chat is opened or a connection is restored.

export '../conversation/tikz_guard.dart' show looksLikeTikz;
export 'engine/human_pacing.dart' show cleanBubble, shortId;

class CompanionEngine {
  CompanionEngine({
    required HumanHub? Function() hub,
    required Iterable<Chat> Function() chats,
    required Chat? Function() latestChat,
    required Map<String, ConversationRun> activeRuns,
    required String Function() nextId,
    required String? Function() openChatId,
    required bool Function() hapticsEnabled,
    required void Function(Chat, int, int) advance,
    required void Function() save,
    required void Function(Chat, String) service,
    required String Function(Msg) describe,
    required String Function(Chat) systemPrompt,
    required Future<List<ChatTurn>> Function(Chat) history,
    required Future<List<ChatTurn>> Function(Chat, String, {AiCancel? cancel}) preparedHistory,
    required Future<List<ChatTurn>?> Function(Chat, ChainNode?, {AiCancel? cancel}) compact,
    required ConversationModel? Function(Chat, {bool trackServing}) modelFor,
    required bool Function(Chat) thinkingFor,
    required CapabilitySwitches Function(Chat) capabilitySwitches,
    required String Function(Chat) skillPrompt,
    required int Function() maxPasses,
    required bool Function(Chat) canSeeImages,
    required void Function(Chat, String) traceThinking,
    required void Function(Chat) endThinking,
    required Future<List<HTool>> Function(Chat, ConversationRun) workspaceTools,
    required Future<String?> Function(Chat) workspacePrompt,
    required Future<Uint8List> Function(Chat, String) workspaceReadBytes,
    void Function(String chatId)? closeWorkspaceSessions,
    required HTool? Function(Chat) skillToolFor,
    required List<HTool> Function(Chat, {required CompanionToolSend send, AiCancel? cancel}) genTools,
    required Future<ToolResultPart> Function(Chat, ConversationRun, ToolCallPart, Map<String, HTool>) executeTool,
    required Future<String> Function(Chat, Msg, ConversationRun) waitForPoll,
    required void Function(String) cancelAskForChat,
    required WorldStore worldBooks,
  }) : _hub = hub,
       _chats = chats,
       _latestChat = latestChat,
       _activeRuns = activeRuns,
       _nextId = nextId,
       _openChatId = openChatId,
       _hapticsEnabled = hapticsEnabled,
       _advance = advance,
       _save = save,
       _service = service,
       _describe = describe,
       _systemPrompt = systemPrompt,
       _history = history,
       _preparedHistory = preparedHistory,
       _compact = compact,
       _modelFor = modelFor,
       _thinkingFor = thinkingFor,
       _capabilitySwitches = capabilitySwitches,
       _skillPrompt = skillPrompt,
       _maxPasses = maxPasses,
       _canSeeImages = canSeeImages,
       _traceThinking = traceThinking,
       _endThinking = endThinking,
       _workspaceTools = workspaceTools,
       _workspacePrompt = workspacePrompt,
       _workspaceReadBytes = workspaceReadBytes,
       _closeWorkspaceSessions = closeWorkspaceSessions,
       _skillToolFor = skillToolFor,
       _genTools = genTools,
       _executeTool = executeTool,
       _waitForPoll = waitForPoll,
       _cancelAskForChat = cancelAskForChat,
       _worldBooks = worldBooks;

  final HumanHub? Function() _hub;
  final Iterable<Chat> Function() _chats;
  final Chat? Function() _latestChat;
  final Map<String, ConversationRun> _activeRuns;
  final String Function() _nextId;
  final String? Function() _openChatId;
  final bool Function() _hapticsEnabled;
  final void Function(Chat, int, int) _advance;
  final void Function() _save;
  final void Function(Chat, String) _service;
  final String Function(Msg) _describe;
  final String Function(Chat) _systemPrompt;
  final Future<List<ChatTurn>> Function(Chat) _history;
  final Future<List<ChatTurn>> Function(Chat, String, {AiCancel? cancel}) _preparedHistory;
  final Future<List<ChatTurn>?> Function(Chat, ChainNode?, {AiCancel? cancel}) _compact;
  final ConversationModel? Function(Chat, {bool trackServing}) _modelFor;
  final bool Function(Chat) _thinkingFor;
  final CapabilitySwitches Function(Chat) _capabilitySwitches;
  final String Function(Chat) _skillPrompt;
  final int Function() _maxPasses;
  final bool Function(Chat) _canSeeImages;
  final void Function(Chat, String) _traceThinking;
  final void Function(Chat) _endThinking;
  final Future<List<HTool>> Function(Chat, ConversationRun) _workspaceTools;
  final Future<String?> Function(Chat) _workspacePrompt;
  final Future<Uint8List> Function(Chat, String) _workspaceReadBytes;
  final void Function(String chatId)? _closeWorkspaceSessions;
  final HTool? Function(Chat) _skillToolFor;
  final List<HTool> Function(Chat, {required CompanionToolSend send, AiCancel? cancel}) _genTools;
  final Future<ToolResultPart> Function(Chat, ConversationRun, ToolCallPart, Map<String, HTool>) _executeTool;
  final Future<String> Function(Chat, Msg, ConversationRun) _waitForPoll;
  final void Function(String) _cancelAskForChat;
  final WorldStore _worldBooks;

  late final _schedulerRunner = HumanSchedulerRunner(
    hub: () => _hub(),
    chats: _chats,
    latestChat: _latestChat,
    activeRuns: _activeRuns,
    nowMs: () => _nowMs,
    modelFor: _modelFor,
    history: _history,
    systemPrompt: _systemPrompt,
    nextId: _nextId,
    save: _save,
    reply: humanReply,
    openChatId: _openChatId,
  );

  bool get humanOn => _hub()?.settings.enabled ?? false;
  int get _nowMs => DateTime.now().millisecondsSinceEpoch;
  bool get _foreground => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Msg? findMsg(Chat c, String ref) {
    final r = ref.trim().replaceAll(RegExp(r'^#|^m:'), '');
    if (r.isEmpty) return null;
    for (final m in c.msgs.reversed) {
      if (m.id == r || shortId(m.id) == r || m.id.endsWith(r)) return m;
    }
    return null;
  }

  // ------------------------------------------------------------- user side

  /// A new message from the user arrived. Everything in flight stops now.
  void humanInterrupt(Chat c) {
    final run = _activeRuns[c.id];
    _cancelAskForChat(c.id);
    if (run == null) return;
    run.onInterrupt?.call();
    run.onInterrupt = null;
    _closeWorkspaceSessions?.call(c.id);
    run.token.cancel();
    if (!identical(_activeRuns[c.id], run)) return;
    _endThinking(c);
    _activeRuns.remove(c.id);
    c.typing = false;
    c.touch();
  }

  void humanOnUser(Chat c, String text) {
    final hh = _hub();
    if (hh == null) return;
    final now = _nowMs;
    final st = c.human;
    st.noteUser(text, now);
    final n = hh.scheduler.suspendForChat(c.id);
    if (n > 0) hh.logGate('user replied: $n pending task(s) of ${c.persona.name} parked for review');
    hh.changed();
  }

  // ------------------------------------------------------------ describing

  String humanDescribe(Msg m, {bool hasAnyTools = true}) {
    var body = m.recalled ? '(you recalled this message${m.recalledText.isEmpty ? '' : ': ${m.recalledText}'})' : _describe(m);
    if (m.edited) body += ' (edited)';
    if (m.pinned) body += ' (pinned)';
    if (m.reply != null) body = '(replying to #${shortId(m.reply!)}) $body';
    return hasAnyTools
        ? '[m:${shortId(m.id)} ${hm(m.time)}] $body'
        : '${hm(m.time)} $body';
  }

  HumanLiveContext get _live =>
      HumanLiveContext(hub: _hub()!, nowMs: () => _nowMs);

  // ---------------------------------------------------------------- output

  /// One bubble from the assistant, with notification handling.
  Msg humanSay(Chat c, String text, {MsgKind kind = MsgKind.text, Map<String, dynamic>? data, String? reply, bool proactive = false}) {
    final m = Msg(id: _nextId(), out: false, text: text, time: _nowMs, reply: reply, kind: kind, data: data, proactive: proactive);
    c.msgs.add(m);
    c.human.noteAi(m.time, proactive: proactive);
    c.human.adjust(energy: -0.15);
    final seen = _openChatId() == c.id && _foreground;
    if (seen) {
      m.data['seen'] = true;
      _advance(c, St.sent, St.read);
    } else {
      c.unread++;
      _hub()?.onNotify?.call(c.id, m.id, c.persona.name, m.preview);
    }
    if (_hapticsEnabled() && seen) {
      try {
        HapticFeedback.lightImpact();
      } catch (_) {}
    }
    c.typing = false;
    c.touch();
    return m;
  }

  String _styled(String text, HumanSettings hs) {
    final t = cleanBubble(text);
    if (t.isEmpty) return '';
    if (_inFence(t)) return t; // a code block keeps its own punctuation
    String? tidied;
    if (hs.punct == 1) {
      tidied = t.replaceAll(RegExp(r'[。.]+$'), '').replaceAll('。', ' ').trim();
    } else if (hs.punct == 2) {
      tidied = t.replaceAll(RegExp(r'[。.，,！!]+$'), '').replaceAll('，', ' ').trim();
    }
    // punctuation style may tidy a bubble but it must never empty it: an
    // answer that vanishes leaves a hole in the model's own history and it
    // ends up asking what it had just said
    return tidied == null || tidied.isEmpty ? t : tidied;
  }

  /// True when [text] carries an unclosed ``` fence anywhere in it, or is
  /// entirely inside one. The punctuation passes and the space collapsing are
  /// prose shaping; neither may touch a code block.
  bool _inFence(String text) {
    var fence = false;
    for (final line in text.split('\n')) {
      if (RegExp(r'^\s*```').hasMatch(line)) fence = !fence;
    }
    return fence;
  }

  // -------------------------------------------------------------- recalling

  String humanRecall(Chat c, String keyword, {String reason = ''}) {
    final hs = _hub()!.settings;
    final st = c.human;
    final now = _nowMs;
    if (!hs.recall) return 'Error: the user disabled message recall.';
    if (st.recallsInLastHour(now) >= hs.recallPerHour) return 'Error: recall limit reached for this hour. Leave the message as it is.';
    final window = hs.recallWindowSec * 1000;
    Msg? best;
    var bestScore = 0.0;
    final k = keyword.trim().toLowerCase();
    for (final m in c.msgs.reversed) {
      if (now - m.time > window) break;
      if (m.out || m.service || m.recalled) continue;
      final hay = (m.text.isEmpty ? m.preview : m.text).toLowerCase();
      final score = k.isEmpty ? 0.5 : (hay.contains(k) ? 1.0 : humanDice(hay, k));
      // a newer message wins a tie, it is the one that was just said
      if (score > bestScore + 0.001 || (best == null && score >= 0.34)) {
        best = m;
        bestScore = score;
      }
    }
    if (best == null || bestScore < 0.34) return 'Error: no message of yours in the last ${hs.recallWindowSec}s matches "$keyword". Only delivered bubbles can be recalled.';
    best.recalled = true;
    best.recalledText = best.text;
    best.recalledAfterRead = best.data['seen'] == true;
    if (!best.recalledAfterRead && c.unread > 0) c.unread--;
    st.recallStamps.add(now);
    st.recallStamps.removeWhere((t) => now - t > 3600000);
    _hub()?.onCancelNotify?.call(best.id);
    c.touch();
    return 'Recalled message #${shortId(best.id)}${best.recalledAfterRead ? ' (the user had already seen it)' : ''}.';
  }

  // ---------------------------------------------------------------- editing

  void humanEdit(Chat c, Msg m, String text) {
    final t = text.trim();
    if (t.isEmpty || t == m.text || m.recalled) return;
    m.edits.add(m.text);
    m.text = t;
    m.edited = true;
    if (!m.out) {
      // an edited assistant message is split again, the same way a streamed one is
      final parts = splitBrText(t);
      if (parts.length > 1) {
        m.text = parts.first;
        final at = c.msgs.indexOf(m);
        for (var i = 1; i < parts.length; i++) {
          c.msgs.insert(at + i, Msg(id: _nextId(), out: false, text: parts[i], time: m.time + i, edited: true, edits: [m.edits.last]));
        }
      }
    }
    c.touch();
    _save();
  }

  void humanPin(Chat c, Msg m, [bool? on]) {
    m.pinned = on ?? !m.pinned;
    c.touch();
    _save();
  }

  void humanAcceptTransfer(Chat c, Msg m, {bool accept = true}) {
    final hh = _hub();
    if (hh == null) return;
    final id = m.data['txId'] as String? ?? '';
    final ok = accept ? hh.wallet.accept(id) : hh.wallet.decline(id);
    if (!ok) return;
    m.data['status'] = accept ? 'accepted' : 'declined';
    hh.changed();
    c.touch();
    _save();
  }

  // ------------------------------------------------------------ the engine

  Future<bool> humanReply(Chat c, {ScheduledTask? task}) async {
    final hh = _hub();
    if (hh == null || _activeRuns.containsKey(c.id)) return false;
    final hs = hh.settings;
    final model = _modelFor(c);
    final unavailable = model?.unavailableReason();
    if (model == null || unavailable != null) {
      _advance(c, St.sending, St.failed);
      final reason = unavailable ?? L10n.current.aiSummaryNoNodes;
      if (task == null) _service(c, reason);
      task?.note = reason;
      return false;
    }

    final st = c.human;
    final run = ConversationRun();
    _activeRuns[c.id] = run;
    final startedAt = _nowMs;
    // the two reply switches, persona override already folded in
    final showThink = _thinkingFor(c);
    st.tick(startedAt);
    final rng = HumanRandom.forTurn(hs, c.id, st.turn++);
    // the no tag fallback cut wanders per turn like everything else here,
    // a fixed width would put every long bubble at the same size
    final parser = BrParser(defaultDelayMs: hs.brDefaultMs, enabled: hs.br, autoSplitChars: max(48, rng.jitter(72, hs.randomRange)));
    final proactive = task != null;
    // a run that starts while a stale typing flag is up recovers to online,
    // the flag itself is owned by the show loop from here on
    final restore = st.status == StatusKind.typing ? StatusKind.online : st.status;
    c.typing = false;

    var pipeline = Future<void>.value();
    final env = ToolEnv(chat: c, run: run, rng: rng, proactive: proactive, flush: () => pipeline);
    final queued = <String>[];
    run.onInterrupt = () {
      final tail = parser.abort().droppedText.trim();
      final dropped = [...queued, if (tail.isNotEmpty) tail];
      if (dropped.isNotEmpty) hh.interruptNotes[c.id] = dropped.join(' | ');
      queued.clear();
      if (st.status == StatusKind.typing) st.status = restore;
    };
    var accepted = false;
    var delivered = 0;
    var toolRuns = 0;
    var displayGeneration = 0;
    String? failure;

    // pause that a person would take, slower when tired, scaled by the knob
    int pause(int ms) {
      final slow = st.energy < 50 ? 1 + (50 - st.energy) / 100 * 0.8 : 1.0;
      return rng.jitter((ms * slow * hs.paceScale).round(), hs.randomRange);
    }

    Future<void> show(BrSegment seg, {required int generation}) async {
      if (generation != displayGeneration) return;
      if (run.cancelled) return;
      // the double check lands when the reply starts being typed: composing
      // is proof the message was read. Idempotent, later bubbles no-op it.
      _advance(c, St.sent, St.read);
      // the pause before this bubble is a hesitation between thoughts, not
      // typing, so the indicator stays off through it
      final hesitate = env.nextAt - _nowMs;
      if (hesitate > 0) await humanSleep(run, hesitate);
      // now the typing itself, timed by the length of the bubble being typed
      final typeMs = typingMs(seg.text, random: rng.raw, spread: hs.randomRange) * (st.energy < 50 ? 1.3 : 1.0);
      if (!run.cancelled && typeMs > 0) {
        c.typing = true;
        st.status = StatusKind.typing;
        c.touch();
        await humanSleep(run, typeMs.round());
      }
      queued.remove(seg.text);
      if (run.cancelled) return;
      final text = _styled(seg.text, hs);
      if (text.isEmpty) return;
      humanSay(c, text, reply: env.quote, proactive: proactive);
      env.quote = null;
      env.textSent++;
      delivered++;
      final bubblePause = humanBubblePause(
        seg.text,
        fixed: hs.pauseMode == 'fixed',
        fixedMs: hs.brDefaultMs,
      );
      env.nextAt = _nowMs + (bubblePause > 0 ? pause(bubblePause) : 0);
      // between bubbles the persona drops back to its baseline, the typing
      // indicator comes back on with the next typing phase or never
      if (!run.cancelled) {
        st.status = restore;
        c.touch();
      }
    }

    void enqueue(List<BrSegment> segs) {
      for (final s in segs) {
        // the urgent quiet-hours check answers exactly <silent> when nothing
        // qualified; that answer is a decision, not a message
        if (s.text.trim() == '<silent>') continue;
        queued.add(s.text);
        final generation = displayGeneration;
        pipeline = pipeline.then(
          (_) => generation == displayGeneration
              ? show(s, generation: generation)
              : Future<void>.value(),
        );
      }
    }

    void onText(String delta) {
      if (run.cancelled) return;
      if (!accepted) {
        accepted = true;
        c.touch();
      }
      enqueue(parser.push(delta));
    }

    try {
      final workspace = await _workspaceTools(c, run);
      if (run.cancelled) return false;
      // read time before the first bubble, the same reason a person does not
      // answer while the message is still whooshing away. The typing indicator
      // stays off through the read and comes on only when the first segment
      // starts waiting to be shown
      env.nextAt = _nowMs + rng.jitter(hs.replyDelayMs, hs.randomRange);
      _advance(c, St.sending, St.sent);
      final lastUser = c.msgs.lastWhere((m) => m.out && !m.service, orElse: () => Msg(id: 'x', out: true, text: '', time: 0)).text;
      final wsBlock = await _workspacePrompt(c);
      if (run.cancelled) return false;
      final liveContext = _live;
      final mcpCatalog = liveContext.mcpCatalog();
      final caps = _capabilities(
        c,
        env,
        workspaceTools: workspace,
        workspacePrompt: wsBlock,
        mcpPrompt: mcpCatalog,
      );
      final toolList = caps.tools;
      final switches = _capabilitySwitches(c);
      final system = [
        _systemPrompt(c),
        if (caps.staticPrompt.isNotEmpty) caps.staticPrompt,
      ].join('\n\n');
      final live = liveContext.build(
        c,
        task: task,
        lastUserText: lastUser,
        humanToolsEnabled: switches.humanToolsEnabled,
        proactiveToolsEnabled: hs.proactive,
        hasAnyTools: toolList.isNotEmpty,
      );
      final event = task == null ? null : ChatTurn('user', [TextPart('[system event: proactive turn] ${templateFor(task.type)}\nYour own note: ${task.prompt}')]);
      final turns = liveContext.attachLive(
        [...await _preparedHistory(c, system, cancel: run.token)],
        live,
        event,
      );

      final loop = await runToolLoop(
        model: model,
        cancel: run.token,
        maxPass: toolList.isEmpty ? 1 : _maxPasses(),
        system: system,
        turns: turns,
        tools: toolList,
        onText: (delta) async => onText(delta),
        onReasoning: showThink
            ? (delta) {
                if (!run.cancelled) _traceThinking(c, delta);
              }
            : null,
        endReasoning: () async => _endThinking(c),
        compact: (attemptNode) async {
          if (run.cancelled) return null;
          final rebuilt = await _compact(c, attemptNode, cancel: run.token);
          if (rebuilt == null || run.cancelled) return null;
          return liveContext.attachLive([...rebuilt], live, event);
        },
        executeTool: (call, table) => _executeTool(c, run, call, table),
        pollSteering: () async {
          if (run.steeringQueue.isEmpty) return null;
          return run.steeringQueue.removeAt(0);
        },
        onEvent: (event) async {
          if (event is LoopPassStart) {
            run.steerable = false;
            parser.resetForNextPass();
          } else if (event is LoopPassEnd && event.pass.hasCalls) {
            run.steerable = true;
            enqueue(parser.finish());
            await pipeline;
          } else if (event is LoopSteeringInjected) {
            run.steerable = false;
            displayGeneration++;
            final dropped = [...queued];
            queued.clear();
            if (dropped.isNotEmpty) {
              final previous = hh.interruptNotes[c.id];
              hh.interruptNotes[c.id] = [
                if (previous != null && previous.isNotEmpty) previous,
                ...dropped,
              ].join(' | ');
            }
            if (!proactive) _service(c, L10n.current.loopSteeringApplied);
          } else if (event is LoopDone && event.result.finishReason == 'length') {
            run.steerable = false;
            if (!proactive) _service(c, L10n.current.loopOutputTruncated);
          } else if (event is LoopDone) {
            run.steerable = false;
          }
        },
        onPass: (pass) async {
          final passFailure = pass.failure;
          if (passFailure != null && pass.hasText) {
            enqueue(parser.release());
            failure = passFailure;
            if (!proactive) _service(c, L10n.current.errorStoppedEarly(passFailure));
            return true;
          }
          enqueue(parser.finish());
          if (passFailure != null && !pass.hasCalls) {
            failure = passFailure;
            if (!proactive) {
              _advance(c, St.sending, St.failed);
              _service(c, passFailure);
            }
            return true;
          }
          return !pass.hasCalls;
        },
      );
      toolRuns += loop.toolRuns;

      await pipeline;
      if (!run.cancelled) {
        _advance(c, St.sending, St.sent);
        if (delivered == 0 && toolRuns == 0 && failure == null) {
          if (st.status == StatusKind.readNoReply || proactive) {
            // a deliberate silence, nothing to apologise for
          } else {
            _advance(c, St.sent, St.read);
            _service(c, L10n.current.errorEmpty);
          }
        }
        _advance(c, St.sent, St.read);
      }
    } catch (error) {
      if (!run.cancelled) {
        enqueue(parser.release());
        failure = error is AiError ? describeErrorL10n(error) : '$error';
        _advance(c, St.sending, St.failed);
        if (!proactive) _service(c, error is AiError ? describeErrorL10n(error) : '${L10n.current.errorUnknown}: $error');
      }
      await pipeline.catchError((Object _) {});
    } finally {
      run.onInterrupt = null;
      if (identical(_activeRuns[c.id], run)) {
        _endThinking(c);
        c.typing = false;
        _closeWorkspaceSessions?.call(c.id);
        if (st.status == StatusKind.typing) st.status = restore;
        if (!run.cancelled) {
          for (final m in c.msgs.where((m) => m.streaming)) {
            m.streaming = false;
          }
          if (!proactive) {
            final n = hh.scheduler.settleSuspended(c.id);
            if (n > 0) hh.logGate('${c.persona.name}: $n parked task(s) dropped after the reply');
          }
          st.adjust(energy: -0.6);
          // a user who is satisfied slowly lifts affection
          if (delivered > 0) {
            st.adjust(affection: 0.05);
            // the post reply dice: one more chance per turn that the assistant
            // speaks on its own soon, so a forgetful model still feels alive.
            // Only after a real reply to a real user turn, never on top of a
            // proactive message, that chain is capped elsewhere.
            if (!proactive && failure == null) {
              final annoyed = hs.annoyScore >= 4.5;
              final t2 = hh.scheduler.rollProactive(chatId: c.id, s: st, cfg: hs, now: _nowMs, rng: rng, userAnnoyed: annoyed, maxConsecutive: c.persona.clingyCap ? c.persona.clingyMax : null);
              if (t2 != null) hh.logGate('${c.persona.name} ${t2.id} [${proactiveWire(t2.type)}] queued by the post reply dice, fires in ${humanAgo(t2.fireAt - _nowMs)}');
            }
          }
        }
        _advance(c, St.sending, St.sent);
        _activeRuns.remove(c.id);
        c.touch();
      }
      hh.changed();
      _save();
      task?.note = failure ?? (delivered == 0 && toolRuns == 0 ? 'the assistant chose to stay silent' : 'sent $delivered bubble(s)');
    }
    return failure == null && !run.cancelled;
  }


  // ------------------------------------------------------------------ tools

  // ------------------------------------------------------------- scheduling

  Future<void> humanTick() => _schedulerRunner.humanTick();

  Future<void> triggerTaskNow(String id) => _schedulerRunner.triggerTaskNow(id);

  Future<void> runDueHeadless() => _schedulerRunner.runDueHeadless();

  Future<void> runClingyHeadless() => _schedulerRunner.runClingyHeadless();

  // ------------------------------------------------------------------ tools

  AssembledCapabilities _capabilities(
    Chat c,
    ToolEnv env, {
    required List<HTool> workspaceTools,
    required String? workspacePrompt,
    required String mcpPrompt,
  }) {
    final hh = _hub()!;
    final hs = hh.settings;

    Future<Msg?> sendNow(String text, {MsgKind kind = MsgKind.text, Map<String, dynamic>? data, String? reply}) async {
      await env.flush();
      if (env.run.cancelled) return null;
      final wait = env.nextAt - _nowMs;
      if (wait > 0) await humanSleep(env.run, wait);
      if (env.run.cancelled) return null;
      final m = humanSay(c, text, kind: kind, data: data, reply: reply ?? env.quote, proactive: env.proactive);
      env.quote = null;
      env.toolMsgs++;
      env.nextAt = _nowMs + env.rng.jitter(350, hs.randomRange);
      return m;
    }

    final ctx = CompanionToolContext(
      chat: c,
      env: env,
      hub: hh,
      worldBooks: _worldBooks,
      canSeeImages: _canSeeImages,
      waitForPoll: _waitForPoll,
      findMsg: findMsg,
      recallMessage: humanRecall,
      timeBlock: (c, now) => _live.timeBlock(c),
      sendNow: sendNow,
      readWorkspaceBytes: (path) => _workspaceReadBytes(c, path),
      sleep: (ms) => humanSleep(env.run, ms),
    );

    final humanTools = <HTool>[
      ...companionScheduleTools(ctx),
      ...companionMemoryTools(ctx),
      ...companionChatTools(ctx),
    ];

    final ask = askQuestionTool((question, options, {required multi}) async {
      final message = await sendNow('', kind: MsgKind.poll, data: {
        'q': question,
        'opts': options,
        'votes': List<int>.filled(options.length, 0),
        'mine': <int>[],
        'multi': multi,
        'quiz': false,
        'anon': true,
        'ask': true,
        'closed': false,
      });
      if (message == null) return 'Interrupted.';
      return _waitForPoll(c, message, env.run);
    });

    final mcpEntries = [
      for (final t in hh.mcp.tools)
        mcp_tool.McpToolEntry(
          key: t.key,
          serverId: t.serverId,
          serverName: t.serverName,
          name: t.name,
          description: t.description,
          schema: t.schema,
        )
    ];
    final progressive = mcp_tool.progressiveMcpTool(
      servers: () => [
        for (final server in hh.mcpServers)
          mcp_tool.McpServerSummary(
            id: server.id,
            name: server.name,
            enabled: server.enabled,
            error: hh.mcp.errors[server.id],
          )
      ],
      tools: () => mcpEntries,
      call: (entry, args) {
        final tool = hh.mcp.tools
            .where((candidate) => candidate.key == entry.key)
            .firstOrNull;
        if (tool == null) {
          return Future.value('Error: that MCP tool is gone.');
        }
        return hh.mcp.call(tool, args);
      },
      permFor: hh.permFor,
      askHandler: hh.askHandler,
    );

    final switches = _capabilitySwitches(c);
    final generationTools = _genTools(
      c,
      send: (text, {kind = MsgKind.text, data}) =>
          sendNow(text, kind: kind, data: data),
      cancel: env.run.token,
    );
    AssembledCapabilities build(bool hasTools) =>
        const CapabilityAssembler().assemble(
          switches: switches,
          inputs: CapabilityInputs(
        baseTools: [
          ...companionMediaTools(ctx),
          ask,
          fetchUrlTool(fetchPage: (url, {required headers}) async {
            final response = await http.get(url, headers: headers);
            return (statusCode: response.statusCode, body: response.body);
          }),
        ],
        humanTools: humanTools,
        workspaceTools: workspaceTools,
        mcpTool: progressive,
        skillTool: _skillToolFor(c),
        generationTools: generationTools,
        humanEnginePromptBlocks: [
          engine_prompt.humanEngineStaticPrompt(hh, c, hasTools: hasTools),
        ],
        humanToolsPromptBlocks: [
          tools_prompt.humanToolsStaticPrompt(
            hh,
            c,
            editableWorld: tools_prompt.hasEditableWorld(_worldBooks, c),
          ),
        ],
        workspacePrompt: workspacePrompt,
        mcpPrompt: mcpPrompt.isEmpty ? null : '# MCP catalogue\n$mcpPrompt',
        skillsPrompt: _skillPrompt(c),
        workspaceReady: workspaceTools.isNotEmpty,
          ),
        );
    final assembled = build(true);
    return assembled.tools.isEmpty ? build(false) : assembled;
  }

}

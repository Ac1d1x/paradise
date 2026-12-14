import '../../../l10n/x.dart';
import '../../conversation/loop_events.dart';
import '../../conversation/reply_run.dart';
import '../../conversation/reply_sink.dart';
import '../../models.dart';
import '../human_models.dart';
import 'br_parser.dart';
import 'human_pacing.dart';
import 'human_run_state.dart';

typedef HumanSay = Msg Function(
  String text, {
  MsgKind kind,
  Map<String, dynamic>? data,
  String? reply,
  bool proactive,
});

/// Humanized presentation for the shared reply loop.
///
/// It turns plain newlines into paced bubbles, owns the typing indicator and
/// flushes the bubble queue before a tool batch runs. It never calls the model
/// loop itself; the loop hands it text and lifecycle events.
class HumanReplySink implements ReplySink {
  HumanReplySink({
    required this.chat,
    required this.run,
    required this.settings,
    required this.state,
    required this.rng,
    required this.parser,
    required this.env,
    required this.proactive,
    required this.restoreStatus,
    required this.say,
    required this.advance,
    required this.service,
    required this.sleep,
    required this.noteInterrupted,
  }) {
    run.onInterrupt = _interrupt;
  }

  final Chat chat;
  final ConversationRun run;
  final HumanSettings settings;
  final HumanState state;
  final HumanRandom rng;
  final BrParser parser;
  final HumanRunState env;
  final bool proactive;
  final StatusKind restoreStatus;
  final HumanSay say;
  final void Function(int from, int to) advance;
  final void Function(String text) service;
  final Future<void> Function(int ms) sleep;
  final void Function(String note) noteInterrupted;

  final List<String> _queued = [];
  Future<void> _pipeline = Future<void>.value();
  var _generation = 0;
  var _accepted = false;
  var _delivered = 0;
  var _reported = false;
  var _passHadText = false;
  var _finished = false;

  int get _now => DateTime.now().millisecondsSinceEpoch;

  @override
  bool get hasDeliveredOutput => _delivered > 0;

  @override
  int get deliveredOutputCount => _delivered;

  void _interrupt() {
    final tail = parser.abort().droppedText.trim();
    final dropped = [..._queued, if (tail.isNotEmpty) tail];
    if (dropped.isNotEmpty) noteInterrupted(dropped.join(' | '));
    _queued.clear();
    if (state.status == StatusKind.typing) state.status = restoreStatus;
  }

  int _pause(int ms) {
    return rng.jitter(
      (ms * settings.paceScale).round(),
      settings.randomRange,
    );
  }

  Future<void> _show(BrSegment segment, {required int generation}) async {
    if (generation != _generation || run.cancelled) return;
    // Composing is proof the user's message was read. The later bubbles are
    // idempotent no-ops.
    advance(St.sent, St.read);
    final hesitate = env.nextAt - _now;
    if (hesitate > 0) await sleep(hesitate);
    final typeMs =
        typingMs(segment.text, random: rng.raw, spread: settings.randomRange);
    if (!run.cancelled && typeMs > 0) {
      chat.typing = true;
      state.status = StatusKind.typing;
      chat.touch();
      await sleep(typeMs.round());
    }
    _queued.remove(segment.text);
    if (run.cancelled) return;
    final text = _styled(segment.text);
    if (text.isEmpty) return;
    say(
      text,
      reply: env.quote,
      proactive: proactive,
    );
    env.quote = null;
    env.textSent++;
    _delivered++;
    final bubblePause = humanBubblePause(
      segment.text,
      fixed: settings.pauseMode == 'fixed',
      fixedMs: settings.brDefaultMs,
    );
    env.nextAt = _now + (bubblePause > 0 ? _pause(bubblePause) : 0);
    if (!run.cancelled) {
      state.status = restoreStatus;
      chat.touch();
    }
  }

  void _enqueue(List<BrSegment> segments) {
    for (final segment in segments) {
      if (segment.text.trim() == '<silent>') continue;
      _queued.add(segment.text);
      final generation = _generation;
      _pipeline = _pipeline.then(
        (_) => generation == _generation
            ? _show(segment, generation: generation)
            : Future<void>.value(),
      );
    }
  }

  String _styled(String text) {
    final trimmed = cleanBubble(text);
    if (trimmed.isEmpty) return '';
    if (_inFence(trimmed)) return trimmed;
    String? tidied;
    if (settings.punct == 1) {
      tidied =
          trimmed.replaceAll(RegExp(r'[。.]+$'), '').replaceAll('。', ' ').trim();
    } else if (settings.punct == 2) {
      tidied = trimmed
          .replaceAll(RegExp(r'[。.，,！!]+$'), '')
          .replaceAll('，', ' ')
          .trim();
    }
    return tidied == null || tidied.isEmpty ? trimmed : tidied;
  }

  /// True when [text] carries an unclosed ``` fence anywhere in it, or is
  /// entirely inside one. The punctuation passes are prose shaping and must
  /// not touch a code block. It lives here rather than in `human_pacing.dart`
  /// because this is its only caller; the pacing copy was never used.
  bool _inFence(String text) {
    var fence = false;
    for (final line in text.split('\n')) {
      if (RegExp(r'^\s*```').hasMatch(line)) fence = !fence;
    }
    return fence;
  }

  @override
  Future<void> onPassStart({bool isWrapUp = false}) async {
    parser.resetForNextPass();
  }

  @override
  Future<void> onText(String delta) async {
    if (run.cancelled || delta.isEmpty) return;
    if (!_accepted) {
      _accepted = true;
      chat.touch();
    }
    _enqueue(parser.push(delta));
  }

  @override
  Future<void> onPassEnd(ToolLoopPass pass) async {
    _passHadText = pass.hasText;
    if (pass.failure != null && pass.hasText) {
      _enqueue(parser.release());
    } else {
      _enqueue(parser.finish());
    }
    if (pass.hasCalls) await _pipeline;
  }

  @override
  Future<void> onSteering(String text, {int skippedTools = 0}) async {
    _generation++;
    final dropped = [..._queued];
    _queued.clear();
    if (dropped.isNotEmpty) noteInterrupted(dropped.join(' | '));
    if (!proactive) service(L10n.current.loopSteeringApplied);
  }

  @override
  Future<void> onPassFailure(String failure) async {
    if (failure.isEmpty) return;
    if (_passHadText) {
      if (!proactive) service(L10n.current.errorStoppedEarly(failure));
      _reported = true;
      return;
    }
    if (!proactive) {
      advance(St.sending, St.failed);
      service(failure);
    }
    _reported = true;
  }

  @override
  Future<void> onFatalFailure(String failure) async {
    if (run.cancelled) return;
    _enqueue(parser.release());
    await _pipeline.catchError((Object _) {});
    if (!proactive) {
      advance(St.sending, St.failed);
      service(failure);
    }
    _reported = true;
  }

  @override
  Future<void> onLoopResult(ToolLoopResult result) async {
    await _pipeline.catchError((Object _) {});
    if (result.finishReason == 'length' && !proactive) {
      service(L10n.current.loopOutputTruncated);
    }
    if (_delivered == 0 &&
        result.toolRuns == 0 &&
        result.failure == null &&
        !_reported) {
      if (state.status == StatusKind.readNoReply || proactive) {
        // A deliberate silence needs no apology.
      } else {
        advance(St.sent, St.read);
        service(L10n.current.errorEmpty);
      }
      _reported = true;
    }
  }

  @override
  Future<void> flushBeforeTools() async {
    await _pipeline;
  }

  @override
  Future<void> finish() async {
    if (_finished) return;
    _finished = true;
    run.onInterrupt = null;
    await _pipeline.catchError((Object _) {});
    if (run.cancelled) return;
    advance(St.sending, St.sent);
    advance(St.sent, St.read);
  }

  @override
  Future<void> abort() async {
    if (_finished) return;
    _finished = true;
    run.onInterrupt = null;
    _interrupt();
  }
}

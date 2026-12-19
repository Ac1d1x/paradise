import '../../../l10n/x.dart';
import '../../conversation/loop_events.dart';
import '../../conversation/reply_run.dart';
import '../../conversation/reply_sink.dart';
import '../../models.dart';
import '../human_models.dart';
import '../sticker_lib.dart';
import 'bubble_splitter.dart';
import 'human_pacing.dart';
import 'human_run_state.dart';

typedef HumanSay = Msg Function(
  String text, {
  MsgKind kind,
  Map<String, dynamic>? data,
  String? reply,
  bool proactive,
});

/// Picks a sticker matching [query] (by id, emotion, tag or name), or null.
typedef HumanStickerPicker = UserSticker? Function(
    String query, HumanRandom rng);

/// Resolves a short message id (e.g. `abc123`) to the full `Msg.id`.
typedef HumanReplyResolver = String? Function(String shortId);

/// Humanized presentation sink for the single shared reply pipeline.
///
/// Splits streamed text into natural bubbles (protecting code, tables, lists),
/// intercepts zero-roundtrip inline `[sticker: ...]` and `[reply: ...]`
/// directives, paces typing, and records interrupted drafts.
class HumanReplySink implements ReplySink {
  HumanReplySink({
    required this.chat,
    required this.run,
    required this.settings,
    required this.state,
    required this.rng,
    required this.splitter,
    required this.env,
    required this.proactive,
    required this.restoreStatus,
    required this.say,
    required this.service,
    required this.sleep,
    required this.nowMs,
    required this.noteInterrupted,
    required this.voiceBubbles,
    this.pickSticker,
    this.resolveReply,
  }) {
    run.onInterrupt = _interrupt;
  }

  static final _exactStickerRe = RegExp(
    r'^\[sticker:\s*([^\]]+?)\s*\]$',
    caseSensitive: false,
  );
  static final _replyPrefixRe = RegExp(
    r'^\[reply:\s*#?([A-Za-z0-9_-]+)\]\s*',
    caseSensitive: false,
  );

  final Chat chat;
  final ConversationRun run;
  final HumanSettings settings;
  final HumanState state;
  final HumanRandom rng;
  final BubbleSplitter splitter;
  final HumanRunState env;
  final bool proactive;
  final StatusKind restoreStatus;
  final HumanSay say;
  final void Function(String text) service;
  final Future<void> Function(int ms) sleep;
  final void Function(String note) noteInterrupted;
  final bool Function() voiceBubbles;
  final HumanStickerPicker? pickSticker;
  final HumanReplyResolver? resolveReply;

  @override
  final List<Msg> spokenMessages = [];
  final List<String> _queued = [];
  Future<void> _pipeline = Future<void>.value();
  var _generation = 0;
  var _accepted = false;
  var _delivered = 0;
  var _reported = false;
  var _passHadText = false;
  var _finished = false;

  final int Function() nowMs;
  int get _now => nowMs();

  @override
  bool get hasDeliveredOutput => _delivered > 0;

  @override
  int get deliveredOutputCount => _delivered;

  void _interrupt() {
    if (_finished) return;
    _finished = true;
    final tail = splitter.abort().trim();
    final dropped = [..._queued, if (tail.isNotEmpty) tail];
    if (dropped.isNotEmpty) noteInterrupted(dropped.join(' | '));
    _queued.clear();
    if (state.status == StatusKind.typing) state.status = restoreStatus;
  }

  int _pause(int ms) => rng.jitter(
        (ms * settings.paceScale).round(),
        settings.jitter,
      );

  Future<void> _show(String segment, {required int generation}) async {
    if (generation != _generation || run.interrupted) return;
    final trimmedSeg = segment.trim();

    // Zero-roundtrip inline `[sticker: ...]` directive.
    final stickerMatch = _exactStickerRe.firstMatch(trimmedSeg);
    if (stickerMatch != null) {
      await _showSticker(stickerMatch.group(1)!.trim(),
          generation: generation, rawSegment: segment);
      return;
    }

    // Optional leading `[reply: #shortId]` directive.
    final voice = BubbleSplitter.voiceLine.firstMatch(trimmedSeg);
    var body = voice == null ? segment : cleanBubble(voice.group(1)!);
    if (body.isEmpty) {
      _queued.remove(segment);
      return;
    }
    String? inlineReply;
    final replyMatch = _replyPrefixRe.firstMatch(body.trimLeft());
    if (replyMatch != null) {
      final token = replyMatch.group(1)!.trim();
      inlineReply = resolveReply?.call(token);
      body = body.trimLeft().substring(replyMatch.end);
    }

    final hesitate = env.nextAt - _now;
    if (hesitate > 0) await sleep(hesitate);
    if (run.interrupted || generation != _generation) return;
    final typeMs = typingMs(body, random: rng.raw, spread: settings.jitter);
    if (!run.interrupted && typeMs > 0) {
      chat.typing = true;
      state.status = StatusKind.typing;
      chat.touch();
      await sleep(typeMs);
    }
    if (run.interrupted || generation != _generation) return;
    _queued.remove(segment);
    final asVoice = voice != null && voiceBubbles();
    final text = asVoice ? body : _styled(body);
    if (text.isEmpty) return;
    final message = say(
      asVoice ? '' : text,
      kind: asVoice ? MsgKind.music : MsgKind.text,
      data: asVoice
          ? {
              'voice': true,
              'text': text,
              'durationMs': estimateVoiceMs(text),
              'path': '',
            }
          : null,
      reply: inlineReply ?? env.quote,
      proactive: proactive,
    );
    env.quote = null;
    if (message.data['seen'] == true) spokenMessages.add(message);
    env.textSent++;
    _delivered++;
    final bubblePause = humanBubblePause(
      body,
      fixed: settings.pauseMode == 'fixed',
      fixedMs: settings.pauseBaseMs,
    );
    env.nextAt = _now + (bubblePause > 0 ? _pause(bubblePause) : 0);
    if (!run.cancelled) {
      state.status = restoreStatus;
      chat.touch();
    }
  }

  Future<void> _showSticker(
    String query, {
    required int generation,
    required String rawSegment,
  }) async {
    _queued.remove(rawSegment);
    if (generation != _generation || run.interrupted) return;
    if (settings.stickerFreq <= 0.02 || pickSticker == null) return;
    if (state.stickerCredit < 1 - 1e-9) return;
    if (!settings.stickerOnly &&
        env.textSent == 0 &&
        !_queued.any((segment) => _styled(segment).isNotEmpty)) {
      return;
    }
    final sticker = pickSticker!(query, rng);
    if (sticker == null) return;

    final hesitate = env.nextAt - _now;
    if (hesitate > 0) await sleep(hesitate);
    if (run.interrupted || generation != _generation) return;
    say(
      '',
      kind: MsgKind.sticker,
      data: {
        'emoji': sticker.kind == StickerKind.emoji ? sticker.value : '',
        'sid': sticker.id,
        'path': sticker.kind == StickerKind.emoji ? '' : sticker.value,
        'gif': sticker.kind == StickerKind.gif,
        'thumb': sticker.thumb,
      },
      reply: env.quote,
      proactive: proactive,
    );
    env.quote = null;
    _delivered++;
    state.stickerCredit = 0;
    env.nextAt = _now + _pause(350);
    if (!run.cancelled) {
      state.status = restoreStatus;
      chat.touch();
    }
  }

  void _enqueue(List<String> segments) {
    for (final segment in segments) {
      if (segment.trim() == '<silent>') continue;
      _queued.add(segment);
      final generation = _generation;
      _pipeline = _pipeline.then(
        (_) => generation == _generation
            ? _show(segment, generation: generation)
            : Future<void>.value(),
      );
    }
  }

  String _styled(String text) {
    // Strip any stray inline directives that survived inside prose.
    final stripped = text
        .replaceAll(BubbleSplitter.stickerTokenRe, '')
        .replaceFirst(_replyPrefixRe, '');
    final trimmed = cleanBubble(stripped);
    if (trimmed.isEmpty) return '';
    if (_inFence(trimmed)) return trimmed;
    String? tidied;
    if (settings.punct == 1) {
      tidied =
          trimmed.replaceAll(_endPeriods, '').replaceAll('。', ' ').trim();
    } else if (settings.punct == 2) {
      tidied = trimmed
          .replaceAll(_endPunctuation, '')
          .replaceAll('，', ' ')
          .trim();
    }
    return tidied == null || tidied.isEmpty ? trimmed : tidied;
  }

  bool _inFence(String text) =>
      _codeFence.hasMatch(text);

  @override
  Future<void> onPassStart({bool isWrapUp = false}) async {
    splitter.resetForNextPass();
  }

  @override
  Future<void> onText(String delta) async {
    if (run.cancelled || delta.isEmpty) return;
    if (!_accepted) {
      _accepted = true;
      chat.touch();
    }
    _enqueue(splitter.push(delta));
  }

  @override
  Future<void> onPassEnd(ToolLoopPass pass) async {
    _passHadText = pass.hasText;
    if (pass.failure != null && pass.hasText) {
      _enqueue(splitter.release());
    } else {
      _enqueue(splitter.finish());
    }
    if (pass.hasCalls) await _pipeline;
  }

  @override
  Future<void> onSteering(String text, {int skippedTools = 0}) async {
    _generation++;
    chat.typing = false;
    if (state.status == StatusKind.typing) state.status = restoreStatus;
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
      service(failure);
    }
    _reported = true;
  }

  @override
  Future<void> onFatalFailure(String failure) async {
    if (run.cancelled) return;
    _enqueue(splitter.release());
    await _pipeline.catchError((Object _) {});
    if (!proactive) {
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
      if (proactive) {
        // Silent proactive runs need no error notice.
      } else {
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
    await _pipeline.catchError((Object _) {});
    if (_finished || run.cancelled) return;
    _finished = true;
    run.onInterrupt = null;
    // One refill per delivered reply, independent of tool passes and bubbles.
    if (_delivered > 0) {
      state.stickerCredit =
          (state.stickerCredit + settings.stickerFreq).clamp(0.0, 1.0);
    }
  }

  @override
  Future<void> abort() async {
    run.onInterrupt = null;
    _interrupt();
  }
}

final _endPeriods = RegExp(r'[。.]+$');
final _endPunctuation = RegExp(r'[。.，,！!]+$');
final _codeFence = RegExp(r'^\s*```', multiLine: true);

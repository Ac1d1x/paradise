import 'dart:async';
import 'dart:collection';
import 'dart:math';

import '../../core/perf.dart';
import '../../l10n/errors.dart';
import '../../l10n/x.dart';
import '../ai/content.dart';
import '../ai/conversation_model.dart';
import '../ai/segmenter.dart';
import '../models.dart';
import 'reply_tool.dart';
import 'tool_loop.dart';

typedef PreparedReply = ({
  String system,
  List<ChatTurn> turns,
  List<HTool> tools
});

class CharacterPacing {
  const CharacterPacing({
    required this.stripMarkdown,
    required this.firstBubbleDelayMs,
    required this.bubbleGapScale,
    required this.jitter,
  });

  final bool stripMarkdown;
  final int firstBubbleDelayMs;
  final double bubbleGapScale;
  final double jitter;
}

Future<void> runPlainReply({
  required Chat chat,
  required ConversationModel model,
  required AiCancel cancel,
  required int maxPass,
  required Future<PreparedReply> Function() prepare,
  required Future<List<ChatTurn>?> Function(ChainNode?) compact,
  required Future<ToolResultPart> Function(ToolCallPart, Map<String, HTool>)
      executeTool,
  required Msg Function(String, {required bool streaming}) append,
  required void Function(int from, int to) advance,
  required void Function(String) notice,
  required void Function() endReasoning,
  void Function(String)? onReasoning,
  CharacterPacing? pacing,
}) async {
  final display = _ReplyDisplay(chat, cancel, append, advance, pacing);
  cancel.addListener(display.close);
  var reported = false;
  try {
    final (:system, :turns, :tools) = await prepare();
    final loop = await runToolLoop(
      model: model,
      cancel: cancel,
      maxPass: maxPass,
      system: system,
      turns: turns,
      tools: tools,
      onText: (delta) async => display.onText(delta),
      onReasoning: onReasoning,
      endReasoning: () async => endReasoning(),
      compact: compact,
      executeTool: executeTool,
      onPass: (pass) async {
        await display.finishPass();
        if (cancel.cancelled) return true;
        final error = pass.outcome.error;
        if (error != null && !pass.hasText && !pass.hasCalls) {
          advance(St.sending, St.failed);
          reported = true;
          notice(pass.failure ?? describeErrorL10n(error));
          return true;
        }
        if (!display.hasText && !pass.hasCalls) {
          advance(St.sent, St.read);
          reported = true;
          notice(L10n.current.errorEmpty);
          return true;
        }
        if (error != null) {
          reported = true;
          notice(L10n.current.errorStoppedEarly(pass.failure ?? describeErrorL10n(error)));
          return true;
        }
        return !pass.hasCalls;
      },
    );
    if (loop.failure != null && !reported) {
      reported = true;
    }

    if (!display.hasText && !reported && !cancel.cancelled) {
      advance(St.sent, St.read);
      notice(L10n.current.errorEmpty);
    }
  } on AiError catch (error) {
    advance(St.sending, St.failed);
    notice(describeErrorL10n(error));
  } catch (error) {
    advance(St.sending, St.failed);
    notice('${L10n.current.errorUnknown}: $error');
  } finally {
    cancel.removeListener(display.close);
    display.close();
    endReasoning();
  }
}

class _ReplyDisplay {
  _ReplyDisplay(this.chat, this.cancel, this.append, this.advance, this.pacing)
      : _segmenter =
            pacing == null ? null : Segmenter(strip: pacing.stripMarkdown) {
    final timing = pacing;
    if (timing != null)
      _nextAt =
          _now + jitterMs(timing.firstBubbleDelayMs, _random, timing.jitter);
  }

  final Chat chat;
  final AiCancel cancel;
  final Msg Function(String, {required bool streaming}) append;
  final void Function(int, int) advance;
  final CharacterPacing? pacing;
  final Segmenter? _segmenter;
  final _buffer = StreamTextBuffer();
  final _segments = Queue<String>();
  final _random = Random();
  var _accepted = false;
  var _segmented = false;
  var _lastPaint = 0;
  var _nextAt = 0;
  Timer? _timer;
  String? _holding;
  Completer<void>? _drained;
  Msg? _live;

  bool get hasText => _live != null || _segmented;
  int get _now => DateTime.now().millisecondsSinceEpoch;

  void onText(String delta) {
    if (cancel.cancelled) return;
    if (!_accepted) {
      _accepted = true;
      chat.touch();
    }
    final segmenter = _segmenter;
    if (segmenter != null) {
      _enqueue(segmenter.push(delta));
    } else if (delta.isNotEmpty) {
      _buffer.add(delta);
      if (_live == null) {
        chat.typing = false;
        advance(St.sent, St.read);
        _live = append(_buffer.value, streaming: true);
        chat.touch();
      } else {
        _paint();
      }
    }
  }

  void _paint({bool force = false}) {
    final current = _live;
    if (current == null) return;
    final now = _now;
    if (!force && now - _lastPaint < 50) return;
    final text = _buffer.value;
    if (current.text == text) return;
    _lastPaint = now;
    current.text = text;
  }

  Future<void> finishPass() async {
    final segmenter = _segmenter;
    if (segmenter == null) {
      _paint(force: true);
      return;
    }
    final drained = _drained = Completer<void>();
    _enqueue(segmenter.flush());
    _pump();
    await drained.future;
  }

  void _enqueue(List<String> texts) {
    if (texts.isEmpty) return;
    _segmented = true;
    _segments.addAll(texts.where((text) => text.trim().isNotEmpty));
    _pump();
  }

  void _pump() {
    if (cancel.cancelled || _timer != null) return;
    if (_holding == null && _segments.isEmpty) {
      _drained?.complete();
      _drained = null;
      return;
    }
    final timing = pacing!;
    final text = _holding ??= _segments.removeFirst();
    final wait = _nextAt - _now;
    if (wait > 0) {
      _timer = Timer(Duration(milliseconds: wait), () {
        _timer = null;
        _pump();
      });
      return;
    }
    advance(St.sent, St.read);
    chat.typing = true;
    chat.touch();
    final duration = typingMs(text, random: _random, spread: timing.jitter);
    _timer = Timer(Duration(milliseconds: duration), () {
      _timer = null;
      _holding = null;
      if (cancel.cancelled) return;
      append(text, streaming: false);
      chat.typing = false;
      _nextAt = _now +
          humanDelay(text,
              random: _random,
              scale: timing.bubbleGapScale,
              spread: timing.jitter);
      chat.touch();
      _pump();
    });
  }

  void close() {
    _timer?.cancel();
    _timer = null;
    _segments.clear();
    _holding = null;
    _drained?.complete();
    _drained = null;
  }
}

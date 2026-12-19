import '../../core/perf.dart';
import '../../l10n/x.dart';
import '../ai/errors.dart';
import '../ai/conversation_model.dart';
import '../models.dart';
import 'loop_events.dart';

/// The presentation end of the one shared reply pipeline.
///
/// The loop owns protocol ordering and tool execution. A sink owns everything
/// the user sees: whether text streams into one bubble or is paced into many,
/// when a typing indicator appears, and how failures are reported. Keeping
/// these concerns behind one interface is what makes the standard and
/// humanized replies share a single loop instead of drifting apart.
abstract interface class ReplySink {
  Future<void> onPassStart({bool isWrapUp = false});
  Future<void> onText(String delta);
  Future<void> onPassEnd(ToolLoopPass pass);
  Future<void> onSteering(String text, {int skippedTools = 0});
  Future<void> onPassFailure(String failure);
  Future<void> onFatalFailure(String failure);
  Future<void> onLoopResult(ToolLoopResult result);
  Future<void> flushBeforeTools();
  Future<void> finish();
  Future<void> abort();
  bool get hasDeliveredOutput;
  int get deliveredOutputCount;
  Iterable<Msg> get spokenMessages;
}

/// The standard, deliberately boring streaming sink: one assistant bubble.
class StreamReplySink implements ReplySink {
  StreamReplySink({
    required this.chat,
    required this.cancel,
    required this.append,
    required this.notice,
    this.proactive = false,
  });

  final bool proactive;
  final Chat chat;
  final AiCancel cancel;
  final Msg Function(String text, {required bool streaming}) append;
  final void Function(String notice) notice;
  final _buffer = StreamTextBuffer();
  var _accepted = false;
  var _reported = false;
  var _lastPaint = 0;
  Msg? _live;
  @override
  List<Msg> get spokenMessages => [if (_live case final message?) message];

  @override
  bool get hasDeliveredOutput => _live != null;

  @override
  int get deliveredOutputCount => _live == null ? 0 : 1;

  int get _now => DateTime.now().millisecondsSinceEpoch;

  @override
  Future<void> onPassStart({bool isWrapUp = false}) async {}

  @override
  Future<void> onText(String delta) async {
    if (cancel.cancelled || delta.isEmpty) return;
    if (!_accepted) {
      _accepted = true;
      chat.touch();
    }
    _buffer.add(delta);
    if (proactive &&
        _live == null &&
        '<silent>'.startsWith(_buffer.value.trim())) {
      return;
    }
    _publish();
  }

  void _publish() {
    if (_live == null) {
      chat.typing = false;
      _live = append(_buffer.value, streaming: true);
      chat.touch();
    } else {
      _paint();
    }
  }

  void flush() => _paint(force: true);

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

  @override
  Future<void> onPassEnd(ToolLoopPass pass) async {
    if (cancel.cancelled) return;
    if (proactive && _live == null) {
      final text = _buffer.value.trim();
      if (text.isEmpty || text == '<silent>') {
        _buffer.value = '';
        return;
      }
      _publish();
    }
    _paint(force: true);
  }

  @override
  Future<void> onSteering(String text, {int skippedTools = 0}) async {
    if (_reported) return;
    notice(L10n.current.loopSteeringApplied);
  }

  @override
  Future<void> onPassFailure(String failure) async {
    if (_reported) return;
    if (failure.isEmpty) {
      _reported = true;
      notice(L10n.current.errorEmpty);
      return;
    }
    if (hasDeliveredOutput) {
      _reported = true;
      notice(L10n.current.errorStoppedEarly(failure));
      return;
    }
    _reported = true;
    notice(failure);
  }

  @override
  Future<void> onFatalFailure(String failure) async {
    _reported = true;
    notice(failure);
  }

  @override
  Future<void> onLoopResult(ToolLoopResult result) async {
    if (result.finishReason == 'length' && !cancel.cancelled) {
      notice(L10n.current.loopOutputTruncated);
    }
  }

  @override
  Future<void> flushBeforeTools() async {}

  @override
  Future<void> finish() async {
    _paint(force: true);
    if (!proactive && !hasDeliveredOutput && !_reported && !cancel.cancelled) {
      notice(L10n.current.errorEmpty);
    }
  }

  @override
  Future<void> abort() async {
    if (_live?.streaming == true) _paint(force: true);
  }
}

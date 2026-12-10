import '../../core/perf.dart';
import '../../l10n/errors.dart';
import '../../l10n/x.dart';
import '../ai/content.dart';
import '../ai/conversation_model.dart';
import '../models.dart';
import 'reply_tool.dart';
import 'tool_loop.dart';

typedef PreparedReply = ({
  String system,
  List<ChatTurn> turns,
  List<HTool> tools
});

/// The standard streaming pipeline.
///
/// Non-companion chats are deliberately one clean bubble: the assistant's
/// pacing, bubble splitting and typing simulation belong exclusively to the
/// humanized engine. Keeping a second CharacterPacing implementation here is
/// what made the two pipelines drift for months.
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
  Future<void> Function(AgentLoopEvent)? onEvent,
  Future<String?> Function()? pollSteering,
  bool Function(ToolCallPart, HTool?)? canRunInParallel,
  int? contextWindowTokens,
}) async {
  final display = _ReplyDisplay(chat, cancel, append, advance);
  cancel.addListener(display.close);
  var reported = false;
  try {
    final (:system, :turns, :tools) = await prepare();
    final loop = await runToolLoop(
      model: model,
      cancel: cancel,
      maxPass: tools.isEmpty ? 1 : maxPass,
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
      onEvent: onEvent,
      pollSteering: pollSteering,
      canRunInParallel: canRunInParallel,
      contextWindowTokens: contextWindowTokens,
    );
    if (loop.failure != null && !reported) {
      reported = true;
    }

    if (!display.hasText && !reported && !cancel.cancelled) {
      advance(St.sent, St.read);
      notice(L10n.current.errorEmpty);
    }
    if (loop.finishReason == 'length' && !cancel.cancelled) {
      notice(L10n.current.loopOutputTruncated);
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
  _ReplyDisplay(this.chat, this.cancel, this.append, this.advance);

  final Chat chat;
  final AiCancel cancel;
  final Msg Function(String, {required bool streaming}) append;
  final void Function(int, int) advance;
  final _buffer = StreamTextBuffer();
  var _accepted = false;
  var _lastPaint = 0;
  Msg? _live;

  bool get hasText => _live != null;
  int get _now => DateTime.now().millisecondsSinceEpoch;

  void onText(String delta) {
    if (cancel.cancelled || delta.isEmpty) return;
    if (!_accepted) {
      _accepted = true;
      chat.touch();
    }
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
    _paint(force: true);
  }

  void close() {
    _paint(force: true);
  }
}

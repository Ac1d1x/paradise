import 'dart:async';

import '../ai/content.dart' show ToolCallPart;
import '../models.dart';
import '../../core/perf.dart';
import 'reply_run.dart';
import 'reply_tool.dart';

/// Trace rows and pending ask polls for one run.
///
/// The state is independent of a Store: callers supply id and clock functions,
/// and the owning chat. That keeps both the transcript row shapes and the
/// blocked-tool lifecycle testable on their own.
class TraceStore {
  TraceStore({required this.nextId, required this.append, required this.nowMs});

  final String Function() nextId;
  final int Function() nowMs;

  // Message identity distinguishes a restored copy with the same ID.
  final askPending =
      <Msg, ({Chat chat, ConversationRun run, Completer<String> answer})>{};

  /// The reasoning row currently being written into, if the last row of this
  /// run is still one.
  final void Function(Chat, Msg) append;
  final _thinking = <Chat, Msg>{};
  final _buffers = <Chat, StreamTextBuffer>{};
  final _timers = <Chat, Timer>{};

  void _publish(Chat chat) {
    _timers.remove(chat)?.cancel();
    _thinking[chat]?.data['body'] = _buffers[chat]?.value;
  }

  void flush() {
    for (final chat in _timers.keys.toList()) {
      _publish(chat);
    }
  }

  /// One step of the model's work, stored as a service message.
  Msg trace(Chat c, Map<String, dynamic> data) {
    final m = Msg(
      id: nextId(),
      out: false,
      text: '',
      time: nowMs(),
      service: true,
      kind: MsgKind.trace,
      data: data,
    );
    append(c, m);
    return m;
  }

  void traceThinking(Chat c, String delta) {
    if (delta.isEmpty) return;
    final open = _thinking[c];
    if (open == null || c.msgs.isEmpty || !identical(c.msgs.last, open)) {
      endThinking(c);
      _thinking[c] = trace(
          c, {'type': 'think', 'body': delta, 't0': nowMs(), 'state': 'run'});
      _buffers[c] = StreamTextBuffer(delta);
      c.touch();
      return;
    }
    final buffer = _buffers[c]!;
    buffer.add(delta);
    // Preserve synchronous reads for short prefixes, then coalesce long streams.
    if (buffer.length <= 64) {
      _publish(c);
    } else {
      _timers.putIfAbsent(
          c, () => Timer(const Duration(milliseconds: 80), () => _publish(c)));
    }
  }

  void endThinking(Chat c) {
    if (!_thinking.containsKey(c)) return;
    _publish(c);
    _buffers.remove(c);
    final row = _thinking.remove(c)!;
    row.data['state'] = 'ok';
    row.data['ms'] = nowMs() - (row.data['t0'] as int? ?? nowMs());
  }

  Msg traceTool(Chat c, ToolCallPart call, {String mcp = ''}) {
    endThinking(c);
    return trace(c, {
      'type': 'tool',
      'tool': call.name,
      'mcp': mcp,
      'args': call.args,
      'result': '',
      'chatId': c.id,
      't0': nowMs(),
      'state': 'run',
    });
  }

  void endTool(Chat c, Msg row,
      {required String result, required bool isError}) {
    row.data['state'] = isError ? 'err' : 'ok';
    row.data['result'] =
        result.length > 4000 ? '${result.substring(0, 4000)}…' : result;
    row.data['ms'] = nowMs() - (row.data['t0'] as int? ?? nowMs());
    c.touch();
  }

  String askAnswerText(Msg m) {
    final d = m.data;
    if ('${d['skipped'] ?? ''}' == 'true' || d['skipped'] == true) {
      return 'The user skipped the question.';
    }
    final opts = List<String>.from((d['opts'] as List?) ?? const []);
    final mine = List<int>.from((d['mine'] as List?) ?? const []);
    final picked = [
      for (final i in mine)
        if (i >= 0 && i < opts.length) opts[i]
    ];
    final custom = '${d['custom'] ?? ''}'.trim();
    if (picked.isEmpty && custom.isEmpty) return 'The user gave no answer.';
    final parts = <String>[];
    if (picked.isNotEmpty) parts.add('chose: ${picked.join(', ')}');
    if (custom.isNotEmpty) parts.add('wrote: $custom');
    return 'The user answered "${d['q'] ?? ''}" — ${parts.join('; ')}.';
  }

  void completeAsk(Msg message, {String? reason}) {
    final pending = askPending.remove(message);
    if (pending == null) return;
    message.data['closed'] = true;
    pending.answer.complete(reason ?? askAnswerText(message));
    pending.chat.touch();
  }

  Msg? waitingFor(Chat chat, ConversationRun? run) {
    for (final item in askPending.entries) {
      if (identical(item.value.chat, chat) && identical(item.value.run, run)) {
        return item.key;
      }
    }
    return null;
  }

  Future<String> waitForPoll(Chat chat, Msg message, ConversationRun run,
      {Duration timeout = const Duration(hours: 1)}) async {
    if (message.data['closed'] == true) return askAnswerText(message);
    if (!chat.msgs.contains(message)) return 'The question was deleted.';
    final answer = Completer<String>();
    askPending[message] = (chat: chat, run: run, answer: answer);
    void cancel() =>
        completeAsk(message, reason: 'The user did not answer (cancelled).');
    final timer = Timer(
        timeout, () => completeAsk(message, reason: 'The question timed out.'));
    final tool = HTool.cancellation;
    tool?.addListener(cancel);
    run.token.addListener(cancel);
    try {
      // Input can arrive while the card is still being paced onto the screen.
      if (!run.cancelled && run.steeringQueue.isNotEmpty) {
        message.data['custom'] = run.takeSteering();
        submitAskPoll(message);
      }
      return await answer.future;
    } finally {
      timer.cancel();
      tool?.removeListener(cancel);
      run.token.removeListener(cancel);
    }
  }

  void cancelForChat(String chatId) {
    for (final item in askPending.entries.toList()) {
      if (item.value.chat.id == chatId) {
        completeAsk(item.key, reason: 'The user did not answer (cancelled).');
      }
    }
  }

  /// Applies a poll/ask vote to [m]. Returns true when [m.data] mutated.
  bool votePoll(Msg m, int idx) {
    final d = m.data;
    if (d['closed'] == true) return false;
    final votes = List<int>.from((d['votes'] as List?) ?? const []);
    var mine = List<int>.from((d['mine'] as List?) ?? const []);
    if (idx < 0 || idx >= votes.length) return false;
    if (d['quiz'] == true && mine.isNotEmpty) return false;
    if (d['multi'] == true) {
      if (mine.contains(idx)) {
        mine.remove(idx);
        votes[idx]--;
      } else {
        mine.add(idx);
        votes[idx]++;
      }
    } else {
      for (final i in mine) {
        votes[i]--;
      }
      if (mine.contains(idx)) {
        mine = [];
      } else {
        mine = [idx];
        votes[idx]++;
      }
    }
    d['votes'] = votes;
    d['mine'] = mine;
    if (d['ask'] == true && d['multi'] != true && mine.isNotEmpty) {
      d['closed'] = true;
      completeAsk(m);
    }
    return true;
  }

  bool setAskCustom(Msg m, String text) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return false;
    final t = text.trim();
    d['custom'] = t.length > 500 ? t.substring(0, 500) : t;
    return true;
  }

  bool submitAskPoll(Msg m) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return false;
    final mine = List<int>.from((d['mine'] as List?) ?? const []);
    final custom = '${d['custom'] ?? ''}'.trim();
    if (mine.isEmpty && custom.isEmpty) return false;
    d['closed'] = true;
    completeAsk(m);
    return true;
  }

  bool skipAskPoll(Msg m) {
    final d = m.data;
    if (d['ask'] != true || d['closed'] == true) return false;
    d['skipped'] = true;
    d['closed'] = true;
    completeAsk(m);
    return true;
  }
}

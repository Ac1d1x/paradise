import 'dart:convert';

import 'package:flutter/services.dart';

import '../ai/content.dart';
import '../models.dart';
import '../settings/store_settings.dart';
import 'chat_host.dart';
import 'chat_persistence.dart';
import 'reply_run.dart';
import 'reply_tool.dart';
import 'trace_store.dart';

/// Output and trace rows belong to the invocation that created them.
class ReplyOutput {
  ReplyOutput(this.chat, this.run, this.settings, this.traces, this.host,
      this.persistence, this.nextId);

  final Chat chat;
  final ConversationRun run;
  final StoreSettings settings;
  final TraceStore traces;
  final ChatRuntimeHost host;
  final ChatPersistence persistence;
  final String Function() nextId;
  Msg? _streaming;

  Msg append(String text,
      {required bool streaming,
      MsgKind kind = MsgKind.text,
      Map<String, dynamic>? data}) {
    if (run.cancelled) throw StateError('Reply cancelled');
    final message = Msg(
        id: nextId(),
        out: false,
        text: text,
        time: DateTime.now().millisecondsSinceEpoch,
        kind: kind,
        data: data,
        streaming: streaming);
    if (settings.haptics) {
      try {
        HapticFeedback.lightImpact();
      } catch (_) {}
    }
    if (streaming) _streaming = message;
    persistence.appendMsg(chat, message);
    if (settings.openId != chat.id) chat.unread++;
    return message;
  }

  void close() {
    if (_streaming case final message?) {
      message.streaming = false;
      persistence.streams.drop(message.id);
    }
  }

  Future<ToolResultPart> execute(
      ToolCallPart call, Map<String, HTool> tools) async {
    if (run.cancelled) throw StateError('Reply cancelled');
    final show = settings.showToolCallsFor(chat);
    final server = show ? host.mcpServerFor(chat, call) : '';
    final row = show ? traces.traceTool(chat, call, mcp: server) : null;
    void finish(String text, bool error) {
      if (row != null && row.data['state'] == 'run') {
        traces.endTool(chat, row, result: text, isError: error);
      }
    }

    void cancel() => finish('Cancelled', true);
    run.token.addListener(cancel);
    try {
      final result =
          await run.withToolRow(row, () => host.invokeTool(call, tools, run));
      if (run.cancelled) throw StateError('Reply cancelled');
      final text = result.result;
      host.logTool(
          '${chat.persona.name}: ${call.name}(${jsonEncode(call.args)}) -> '
          '${text.length > 160 ? '${text.substring(0, 160)}…' : text}');
      finish(text, result.isError);
      return result;
    } catch (error) {
      finish('$error', true);
      rethrow;
    } finally {
      run.token.removeListener(cancel);
    }
  }
}

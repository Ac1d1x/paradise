import 'dart:async';

import '../ai/content.dart';
import '../ai/errors.dart';
import 'reply_tool.dart';

typedef ReplyToolPermission = ToolPerm? Function(String tool,
    {required bool external});
typedef ReplyToolApproval = Future<bool> Function(
    String tool, Map<String, dynamic> args);

/// Keeps one huge MCP/page/command result from swallowing the context window.
/// Head and tail survive because the beginning usually contains the answer and
/// the end contains the exit status. Already-truncated workspace output is left
/// alone so the marker is idempotent.
String truncateToolOutput(String text, {int maxOutputChars = 16000}) {
  if (maxOutputChars <= 0 || text.length <= maxOutputChars) return text;
  if (text.contains('...[truncated ') || text.contains('[truncated ')) {
    return text;
  }
  final headChars = (maxOutputChars * 0.55).round();
  final tailChars = maxOutputChars - headChars;
  final omitted = text.length - headChars - tailChars;
  return '${text.substring(0, headChars)}'
      '\n...[truncated $omitted chars]...\n'
      '${text.substring(text.length - tailChars)}';
}

Future<ToolResultPart> executeReplyTool(
  ToolCallPart call,
  Map<String, HTool> table, {
  AiCancel? cancel,
  ReplyToolPermission? permFor,
  ReplyToolApproval? askHandler,
  int maxOutputChars = 16000,
}) async {
  ToolResultPart result(String text, {bool isError = false}) => ToolResultPart(
      callId: call.id, name: call.name, result: text, isError: isError);

  final tool = table[call.name];
  if (tool == null) {
    return result('Error: unknown tool ${call.name}.', isError: true);
  }

  final permission = permFor?.call(tool.name, external: tool.external) ??
      (tool.external ? ToolPerm.ask : ToolPerm.allow);
  if (permission == ToolPerm.deny) {
    return result(
      'Permission denied: the user has forbidden the tool "${tool.name}". Do not call it again in this conversation, and if it matters tell the user you are not allowed to.',
      isError: true,
    );
  }
  final child = AiCancel();
  final stopped = Completer<void>();
  void stop() {
    child.cancel();
    stopped.complete();
  }

  Future<T> guarded<T>(Future<T> task) => Future.any([
        task,
        stopped.future.then<T>((_) => throw StateError('Cancelled')),
      ]);
  cancel?.addListener(stop);
  try {
    if (child.cancelled) throw StateError('Cancelled');
    if (permission == ToolPerm.ask &&
        (askHandler == null ||
            !await guarded(askHandler(tool.name, call.args)))) {
      return result(
        'The user did not approve the tool "${tool.name}"${askHandler == null ? ' (nobody is looking at the app right now)' : ''}. Do not retry it.',
        isError: true,
      );
    }
    if (child.cancelled) throw StateError('Cancelled');
    final cap = (tool.name == 'exec_command' ||
            tool.name == 'write_stdin' ||
            tool.name == 'ask')
        ? const Duration(hours: 1)
        : const Duration(minutes: 1);
    final outcome = await guarded(tool.invoke(call.args, child)).timeout(cap);
    if (child.cancelled) throw StateError('Cancelled');
    return ToolResultPart(
      callId: call.id,
      name: tool.name,
      result: truncateToolOutput(
        outcome.text,
        maxOutputChars: maxOutputChars,
      ),
      images: outcome.images,
      isError: outcome.isError,
    );
  } catch (error) {
    child.cancel();
    return result('Error: $error', isError: true);
  } finally {
    cancel?.removeListener(stop);
  }
}

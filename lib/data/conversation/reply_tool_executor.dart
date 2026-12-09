import '../ai/content.dart';
import 'reply_tool.dart';
import 'tool_permission.dart' show ToolPerm;

typedef ReplyToolPermission = ToolPerm? Function(String tool,
    {required bool external});
typedef ReplyToolApproval = Future<bool> Function(
    String tool, Map<String, dynamic> args);

Future<ToolResultPart> executeReplyTool(
  ToolCallPart call,
  Map<String, HTool> table, {
  ReplyToolPermission? permFor,
  ReplyToolApproval? askHandler,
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
  if (permission == ToolPerm.ask &&
      (askHandler == null || !await askHandler(tool.name, call.args))) {
    return result(
      'The user did not approve the tool "${tool.name}"${askHandler == null ? ' (nobody is looking at the app right now)' : ''}. Do not retry it.',
      isError: true,
    );
  }

  try {
    final cap = (tool.name == 'shell' || tool.name == 'ask')
        ? const Duration(hours: 1)
        : const Duration(minutes: 1);
    return result(await tool.run(call.args).timeout(cap));
  } catch (error) {
    return result('Error: $error', isError: true);
  }
}

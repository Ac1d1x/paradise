import '../ai/content.dart';
import 'reply_tool.dart';

/// True only for a known read-only call that will not ask the user anything.
///
/// This is deliberately a small allow-list. Anything that writes, opens a
/// session, sends a message, touches the wallet or needs approval is a serial
/// barrier even when it looks harmless.
bool isReadOnlyParallelSafe(
  ToolCallPart call,
  HTool? tool, {
  required bool needsApproval,
}) {
  if (tool == null || needsApproval) return false;
  final action = '${call.args['action'] ?? ''}'.trim().toLowerCase();
  return switch (call.name) {
    'view_image' || 'fetch_url' || 'get_time' || 'read_skill' => true,
    'memory' => action == 'search',
    'mcp' => action == 'list' || action == 'inspect',
    _ => false,
  };
}

/// Splits a batch into adjacent read-only groups separated by serial barriers.
/// The flattened groups keep the model's original call order.
List<List<ToolCallPart>> adjacentParallelGroups(
  List<ToolCallPart> calls,
  Map<String, HTool> table, {
  required bool Function(ToolCallPart call, HTool? tool) canRunInParallel,
}) {
  final groups = <List<ToolCallPart>>[];
  var i = 0;
  while (i < calls.length) {
    final call = calls[i];
    final parallel = canRunInParallel(call, table[call.name]);
    final group = <ToolCallPart>[call];
    i++;
    if (parallel) {
      while (i < calls.length &&
          canRunInParallel(calls[i], table[calls[i].name])) {
        group.add(calls[i]);
        i++;
      }
    }
    groups.add(group);
  }
  return groups;
}

import 'dart:convert';

import 'conversation/ask_tool.dart';
import 'conversation/capability_assembler.dart';
import 'conversation/mcp_tool.dart';
import 'mcp/mcp_client.dart' show McpException;
import 'conversation/reply_tool.dart';
import 'tool_center.dart';

typedef CapabilityAsk = Future<String> Function(
  String question,
  List<String> options, {
  required bool multi,
});

/// The single place in the app that turns runtime modules into the model's
/// tool list and cache-stable prompt blocks.
class CapabilityComposer {
  const CapabilityComposer({required this.tools});

  final ToolCenter tools;

  AssembledCapabilities assemble({
    required CapabilitySwitches switches,
    required CapabilityAsk ask,
    required HTool? sendCard,
    List<HTool> humanTools = const [],
    String Function()? humanEnginePrompt,
    List<HTool> workspaceTools = const [],
    required String? workspacePrompt,
    required HTool? skillTool,
    required String? skillsPrompt,
    List<HTool> webTools = const [],
  }) {
    final baseTools = <HTool>[
      if (sendCard != null) sendCard,
      askQuestionTool((question, options, {required multi}) =>
          ask(question, options, multi: multi)),
    ];
    return const CapabilityAssembler().assemble(
      switches: switches,
      inputs: CapabilityInputs(
        baseTools: baseTools,
        humanTools: humanTools,
        workspaceTools: workspaceTools,
        mcpTool: _mcpTool(),
        skillTool: skillTool,
        webTools: webTools,
        humanEnginePrompt: humanEnginePrompt,
        workspacePrompt: workspacePrompt,
        skillsPrompt: skillsPrompt,
      ),
      permFor: tools.permFor,
    );
  }

  HTool? _mcpTool() {
    final directoryVersion = tools.mcpConfigVersion;
    final servers = [
      for (final server in tools.mcpServers)
        McpServerSummary(
          id: server.id,
          name: server.name,
          enabled: server.enabled,
          error: tools.mcp.errors[server.id],
        ),
    ];
    final entries = [
      for (final tool in tools.mcp.tools)
        McpToolEntry(
          key: tool.key,
          serverId: tool.serverId,
          serverName: tool.serverName,
          name: tool.name,
          description: tool.description,
          schema: tool.schema,
        ),
    ];
    return progressiveMcpTool(
      servers: () => servers,
      tools: () => entries,
      call: (entry, args) {
        final tool = tools.mcp.tools
            .where((candidate) => candidate.key == entry.key)
            .firstOrNull;
        if (directoryVersion != tools.mcpConfigVersion ||
            tool == null ||
            tool.serverId != entry.serverId ||
            tool.name != entry.name ||
            jsonEncode(tool.schema) != jsonEncode(entry.schema)) {
          throw McpException(
              'MCP tool changed after this request was prepared. Refresh the tool list before calling it.');
        }
        return tools.mcp.call(tool, args, cancel: HTool.cancellation);
      },
      permFor: tools.permFor,
      askHandler: tools.askHandler,
    );
  }
}

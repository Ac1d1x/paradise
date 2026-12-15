import 'conversation/ask_tool.dart';
import 'conversation/capability_assembler.dart';
import 'conversation/mcp_tool.dart';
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
    String Function(bool hasTools)? humanEnginePrompt,
    List<HTool> workspaceTools = const [],
    required String? workspacePrompt,
    required String? genPrompt,
    required HTool? skillTool,
    required String? skillsPrompt,
    List<HTool> webTools = const [],
    List<HTool> generationTools = const [],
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
        generationTools: generationTools,
        humanEnginePrompt: humanEnginePrompt,
        genPrompt: genPrompt,
        workspacePrompt: workspacePrompt,
        skillsPrompt: skillsPrompt,
      ),
    );
  }

  HTool? _mcpTool() {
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
        if (tool == null) {
          return Future.value('Error: that MCP tool is gone.');
        }
        return tools.mcp.call(tool, args);
      },
      permFor: tools.permFor,
      askHandler: tools.askHandler,
    );
  }
}

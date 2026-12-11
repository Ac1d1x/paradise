import 'package:http/http.dart' as http;

import 'conversation/ask_tool.dart';
import 'conversation/capability_assembler.dart';
import 'conversation/clock_tool.dart';
import 'conversation/fetch_tool.dart';
import 'conversation/mcp_tool.dart';
import 'conversation/reply_tool.dart';
import 'human/hub.dart';
import 'models.dart';

typedef CapabilityAsk = Future<String> Function(
  String question,
  List<String> options, {
  required bool multi,
});

/// The one place both reply modes turn runtime pieces into the model's tool
/// surface and static prompt blocks.
///
/// The standard pipeline and the companion engine still differ in how they
/// send a card or ask a poll, so those two callbacks come from the caller.
/// Everything else — MCP discovery, clock, fetch, the fixed paragraph order —
/// is written once here.
class CapabilityComposer {
  const CapabilityComposer({required this.hub, required this.nowMs});

  final HumanHub? hub;
  final int Function() nowMs;

  AssembledCapabilities assemble({
    required Chat chat,
    required CapabilitySwitches switches,
    required CapabilityAsk ask,
    required HTool? sendCard,
    List<HTool> humanTools = const [],
    String Function(bool hasTools)? humanEnginePrompt,
    List<String> humanToolsPromptBlocks = const [],
    List<HTool> workspaceTools = const [],
    required String? workspacePrompt,
    required String? worldEditablePrompt,
    required String? genPrompt,
    required HTool? skillTool,
    required String? skillsPrompt,
    List<HTool> generationTools = const [],
  }) {
    final baseTools = <HTool>[
      if (sendCard != null) sendCard,
      clockTool(() => (
            nowMs: nowMs(),
            lastUserAt: chat.human.lastUserAt,
            lastAiAt: chat.human.lastAiAt,
          )),
      askQuestionTool((question, options, {required multi}) =>
          ask(question, options, multi: multi)),
      fetchUrlTool(
        fetchPage: (url, {required headers}) async {
          final response = await http.get(url, headers: headers);
          return (statusCode: response.statusCode, body: response.body);
        },
      ),
    ];
    return const CapabilityAssembler().assemble(
      switches: switches,
      inputs: CapabilityInputs(
        baseTools: baseTools,
        humanTools: humanTools,
        workspaceTools: workspaceTools,
        mcpTool: _mcpTool(),
        skillTool: skillTool,
        generationTools: generationTools,
        humanEnginePrompt: humanEnginePrompt,
        humanToolsPromptBlocks: humanToolsPromptBlocks,
        worldEditablePrompt: worldEditablePrompt,
        genPrompt: genPrompt,
        workspacePrompt: workspacePrompt,
        skillsPrompt: skillsPrompt,
      ),
    );
  }

  HTool? _mcpTool() {
    final h = hub;
    if (h == null) return null;
    final servers = [
      for (final server in h.mcpServers)
        McpServerSummary(
          id: server.id,
          name: server.name,
          enabled: server.enabled,
          error: h.mcp.errors[server.id],
        ),
    ];
    final entries = [
      for (final tool in h.mcp.tools)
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
        final tool = h.mcp.tools
            .where((candidate) => candidate.key == entry.key)
            .firstOrNull;
        if (tool == null) {
          return Future.value('Error: that MCP tool is gone.');
        }
        return h.mcp.call(tool, args);
      },
      permFor: h.permFor,
      askHandler: h.askHandler,
    );
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/ask_tool.dart';
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/clock_tool.dart';
import 'package:paradise/data/conversation/fetch_tool.dart';
import 'package:paradise/data/conversation/reply_tool.dart';

void main() {
  test('a workspace-bound Agent run keeps every configured tool stable', () {
    final workspace = [
      HTool('exec_command', '', {}, (_) async => ''),
      HTool('write_stdin', '', {}, (_) async => ''),
      HTool('apply_patch', '', {}, (_) async => ''),
      HTool('view_image', '', {}, (_) async => ''),
    ];
    final skill = HTool('read_skill', '', {}, (_) async => '');
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        workspaceEnabled: true,
        skillsEnabled: true,
        mcpEnabled: false,
      ),
      inputs: CapabilityInputs(
        baseTools: [
          clockTool(() => (nowMs: 0, lastUserAt: 0, lastAiAt: 0)),
          askQuestionTool((_, __, {required multi}) async => ''),
          fetchUrlTool(
            fetchPage: (_, {required headers}) async =>
                (statusCode: 200, body: ''),
          ),
        ],
        workspaceTools: workspace,
        skillTool: skill,
      ),
    );
    final names = caps.tools
        .map((tool) => tool.name)
        .toList();
    expect(names, [
      'apply_patch',
      'ask',
      'exec_command',
      'fetch_url',
      'get_time',
      'read_skill',
      'view_image',
      'write_stdin',
    ]);
    expect(names, isNot(contains('list_mcp_servers')));
  });
}

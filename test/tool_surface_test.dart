import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/ask_tool.dart';
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/clock_tool.dart';
import 'package:paradise/data/conversation/fetch_tool.dart';
import 'package:paradise/data/conversation/reply_tool.dart';

void main() {
  test('a workspace-bound Agent run offers the four modern tools, ask and '
      'skills without duplicate utility tools', () {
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
        workspaceReady: true,
      ),
    );
    final names = caps.tools
        .map((tool) => tool.name)
        .toList();
    expect(names, [
      'ask',
      'exec_command',
      'write_stdin',
      'apply_patch',
      'view_image',
      'read_skill',
    ]);
    expect(names, isNot(contains('get_time')));
    expect(names, isNot(contains('fetch_url')));
    expect(names, isNot(contains('list_mcp_servers')));
  });
}

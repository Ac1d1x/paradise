import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/agent/agent_mode.dart';
import 'package:paradise/data/conversation/reply_tool.dart';

void main() {
  test('a workspace-bound Agent run offers the four modern tools, ask and '
      'skills without duplicate utility tools', () {
    final mode = AgentMode(
      clock: () => (nowMs: 0, lastUserAt: 0, lastAiAt: 0),
      askPoll: (_, __, {required multi}) async => '',
      fetchPage: (_, {required headers}) async => (statusCode: 200, body: ''),
    );
    final workspace = [
      HTool('exec_command', '', {}, (_) async => ''),
      HTool('write_stdin', '', {}, (_) async => ''),
      HTool('apply_patch', '', {}, (_) async => ''),
      HTool('view_image', '', {}, (_) async => ''),
    ];
    final skill = HTool('read_skill', '', {}, (_) async => '');
    final names = mode
        .tools(
          workspaceTools: workspace,
          skillTool: skill,
          includeUtilities: false,
        )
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

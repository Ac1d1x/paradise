import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/settings/store_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

HTool _tool(String name) => HTool(name, '', {}, (_) async => name);

CapabilityInputs _inputs({
  bool workspaceReady = false,
  bool generation = false,
}) =>
    CapabilityInputs(
      baseTools: [
        _tool('send_card'),
        _tool('ask'),
        _tool('get_time'),
        _tool('fetch_url'),
      ],
      humanTools: [
        _tool('memory'),
        _tool('schedule'),
        _tool('chat_action'),
      ],
      workspaceTools: [_tool('exec_command'), _tool('view_image')],
      mcpTool: _tool('mcp'),
      skillTool: _tool('read_skill'),
      generationTools: [if (generation) _tool('draw')],
      humanEnginePromptBlocks: const ['# OUTPUT CONTRACT'],
      humanToolsPromptBlocks: const ['# Memory tool'],
      workspacePrompt: 'workspace',
      mcpPrompt: 'mcp',
      skillsPrompt: 'skills',
      workspaceReady: workspaceReady,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all five modules off and no generation tools gives a pure chat',
      () {
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        baseToolsEnabled: false,
        humanEngineEnabled: false,
        humanToolsEnabled: false,
        workspaceEnabled: false,
        mcpEnabled: false,
        skillsEnabled: false,
      ),
      inputs: _inputs(),
    );
    expect(caps.tools, isEmpty);
    expect(caps.staticPrompt, isEmpty);
  });

  test('base tools stand alone and the human engine hides duplicate clock',
      () {
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        humanEngineEnabled: true,
        humanToolsEnabled: false,
        mcpEnabled: false,
        skillsEnabled: false,
        workspaceEnabled: false,
      ),
      inputs: _inputs(),
    );
    expect(caps.tools.map((tool) => tool.name),
        ['send_card', 'ask', 'fetch_url']);
    expect(caps.staticPrompt, contains('# OUTPUT CONTRACT'));
    expect(caps.staticPrompt, isNot(contains('# Memory tool')));
    expect(caps.tools.map((tool) => tool.name), isNot(contains('memory')));
  });

  test('human tools need both the engine and their own sub-switch', () {
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        baseToolsEnabled: false,
        humanEngineEnabled: true,
        humanToolsEnabled: true,
        mcpEnabled: false,
        skillsEnabled: false,
        workspaceEnabled: false,
      ),
      inputs: _inputs(),
    );
    expect(caps.tools.map((tool) => tool.name),
        ['memory', 'schedule', 'chat_action']);
    expect(caps.staticPrompt, contains('# OUTPUT CONTRACT'));
    expect(caps.staticPrompt, contains('# Memory tool'));
  });

  test('workspace ready removes duplicate base clock and fetch tools', () {
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(workspaceEnabled: true),
      inputs: _inputs(workspaceReady: true),
    );
    final names = caps.tools.map((tool) => tool.name).toList();
    expect(names, containsAll(['send_card', 'ask', 'exec_command', 'view_image']));
    expect(names, isNot(contains('get_time')));
    expect(names, isNot(contains('fetch_url')));
  });

  test('mcp and skills can be switched independently', () {
    final mcpOnly = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        baseToolsEnabled: false,
        mcpEnabled: true,
        skillsEnabled: false,
      ),
      inputs: _inputs(),
    );
    expect(mcpOnly.tools.map((tool) => tool.name), ['mcp']);
    final skillsOnly = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        baseToolsEnabled: false,
        mcpEnabled: false,
        skillsEnabled: true,
      ),
      inputs: _inputs(),
    );
    expect(skillsOnly.tools.map((tool) => tool.name), ['read_skill']);
  });

  test('old showThinking and agentMode keys migrate into process details',
      () async {
    SharedPreferences.setMockInitialValues({
      'showThinking': true,
      'agentMode': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final settings = StoreSettings(
      prefs: prefs,
      notify: ({bool dataChanged = true}) {},
      backupDirty: () {},
    )..load();
    expect(settings.showProcessDetails, isTrue);
    expect(settings.showThinking, isTrue);
    expect(settings.showToolCalls, isTrue);
    expect(settings.baseToolsEnabled, isTrue);
    expect(settings.mcpEnabled, isTrue);
    expect(settings.skillsEnabled, isTrue);
  });

  test('old human settings keep companion tools enabled by default', () {
    expect(HumanSettings.fromJson({}).toolsEnabled, isTrue);
    expect(HumanSettings.fromJson({'toolsEnabled': false}).toolsEnabled,
        isFalse);
  });
}

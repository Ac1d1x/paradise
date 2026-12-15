import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/settings/store_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

HTool _tool(String name) => HTool(name, '', {}, (_) async => name);

CapabilityInputs _inputs({bool generation = false}) => CapabilityInputs(
      baseTools: [
        _tool('send_card'),
        _tool('ask'),
      ],
      humanTools: [
        _tool('remind'),
      ],
      workspaceTools: [_tool('exec_command'), _tool('view_image')],
      mcpTool: _tool('mcp'),
      skillTool: _tool('read_skill'),
      generationTools: [if (generation) _tool('generate_image')],
      humanEnginePrompt: (_) => '# How you text',
      workspacePrompt: 'workspace',
      skillsPrompt: 'skills',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all five modules off and no generation tools gives a pure chat', () {
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        baseToolsEnabled: false,
        humanEngineEnabled: false,
        humanToolsEnabled: false,
        workspaceEnabled: false,
        mcpEnabled: false,
        skillsEnabled: false,
      ),
      inputs: const CapabilityInputs(),
    );
    expect(caps.tools, isEmpty);
    expect(caps.staticPrompt, isEmpty);
  });

  test('base tools stand alone and human engine adds speaking style without memory tool',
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
    expect(caps.tools.map((tool) => tool.name), ['ask', 'send_card']);
    expect(caps.staticPrompt, contains('# How you text'));
    expect(caps.tools.map((tool) => tool.name), isNot(contains('memory')));
    expect(caps.tools.map((tool) => tool.name), isNot(contains('remind')));
  });

  test('human remind tool needs both the engine and its own sub-switch', () {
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
    expect(caps.tools.map((tool) => tool.name), ['remind']);
    expect(caps.staticPrompt, contains('# How you text'));
    expect(caps.staticPrompt, contains('# Tools'));
  });

  test('workspace tools combine cleanly with lean base tools', () {
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(workspaceEnabled: true),
      inputs: _inputs(),
    );
    final names = caps.tools.map((tool) => tool.name).toList();
    expect(names,
        containsAll(['send_card', 'ask', 'exec_command', 'view_image']));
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
      inputs: CapabilityInputs(
        mcpTool: _tool('mcp'),
        skillTool: _tool('read_skill'),
      ),
    );
    expect(mcpOnly.tools.map((tool) => tool.name), ['mcp']);
    final skillsOnly = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        baseToolsEnabled: false,
        mcpEnabled: false,
        skillsEnabled: true,
      ),
      inputs: CapabilityInputs(
        mcpTool: _tool('mcp'),
        skillTool: _tool('read_skill'),
      ),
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

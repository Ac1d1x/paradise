import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/human/engine/human_engine_prompt.dart';
import 'package:paradise/data/human/hub.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

HTool _tool(String name) => HTool(name, '', {}, (_) async => name);

CapabilityInputs _inputs() => CapabilityInputs(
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
      humanEnginePrompt: () => '# How you text',
      workspacePrompt: 'workspace',
      skillsPrompt: 'skills',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('disabling all tools gives a pure chat', () {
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

  test(
      'base tools stand alone and human engine adds speaking style without memory tool',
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

  test('human tools work independently of prompt and split-engine switches',
      () {
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        baseToolsEnabled: false,
        humanEngineEnabled: false,
        humanPromptEnabled: false,
        humanSplitEngineEnabled: false,
        humanToolsEnabled: true,
        mcpEnabled: false,
        skillsEnabled: false,
        workspaceEnabled: false,
      ),
      inputs: _inputs(),
    );
    expect(caps.tools.map((tool) => tool.name), ['remind']);
    expect(caps.staticPrompt, contains('# Tools'));
  });

  test('workspace tools combine cleanly with lean base tools', () {
    final caps = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(workspaceEnabled: true),
      inputs: _inputs(),
    );
    final names = caps.tools.map((tool) => tool.name).toList();
    expect(
        names, containsAll(['send_card', 'ask', 'exec_command', 'view_image']));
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

  test('old human settings keep companion tools enabled by default', () {
    expect(HumanSettings.fromJson({}).toolsEnabled, isTrue);
    expect(
        HumanSettings.fromJson({'toolsEnabled': false}).toolsEnabled, isFalse);
  });

  test('legacy human enabled value initializes both presentation switches', () {
    final oldOff = HumanSettings.fromJson({'enabled': false});
    expect(oldOff.promptEnabled, isFalse);
    expect(oldOff.splitEngineEnabled, isFalse);
    final custom = HumanSettings.fromJson({
      'enabled': false,
      'promptEnabled': true,
      'splitEngineEnabled': false,
    });
    expect(custom.promptEnabled, isTrue);
    expect(custom.splitEngineEnabled, isFalse);
  });

  test('human style and structured reply instructions switch independently',
      () async {
    SharedPreferences.setMockInitialValues({});
    final hub = await HumanHub.load(await SharedPreferences.getInstance());
    final styleOnly = humanEngineStaticPrompt(
      hub,
      chatId: 'chat',
      promptEnabled: true,
      splitEngineEnabled: false,
    );
    expect(styleOnly, contains('# How you text'));
    expect(styleOnly, isNot(contains('[reply:')));

    final splitOnly = humanEngineStaticPrompt(
      hub,
      chatId: 'chat',
      promptEnabled: false,
      splitEngineEnabled: true,
    );
    expect(splitOnly, contains('# Reply format'));
    expect(splitOnly, contains('[reply:3]'));
    expect(splitOnly, isNot(contains('# How you text')));

    expect(
      humanEngineStaticPrompt(
        hub,
        chatId: 'chat',
        promptEnabled: false,
        splitEngineEnabled: false,
      ),
      isEmpty,
    );
  });
}

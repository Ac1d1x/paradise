import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/agent/agent_mode.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/conversation/ask_tool.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/conversation/generation_tools.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/speech_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/workspace/workspace_tools.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _skill = '''---
name: Schema Skill
description: A skill used to check tool schemas.
---

Body.
''';

void _expectRootSchema(HTool tool) {
  final schema = tool.spec.parameters;
  expect(schema['type'], 'object', reason: tool.name);
  expect(schema['properties'], isA<Map>(), reason: tool.name);
  final properties = schema['properties'] as Map;
  expect(
    properties['type'] == 'object' && properties['properties'] is Map,
    isFalse,
    reason: '${tool.name} was wrapped twice',
  );
  final required = schema['required'];
  if (required != null) {
    expect(required, isA<List>(), reason: tool.name);
    for (final field in required as List) {
      expect(properties, contains(field), reason: tool.name);
    }
  }
}

void main() {
  test('workspace tools turn full schemas into one root object', () {
    for (final name in WorkspaceTools.toolNames) {
      final tool = HTool.rich(
        name,
        WorkspaceTools.descriptionFor(name),
        WorkspaceTools.schemaFor(name),
        (_) async => const ToolRunResult('ok'),
        required: WorkspaceTools.requiredFor(name),
      );
      _expectRootSchema(tool);
      expect(tool.spec.parameters['required'],
          WorkspaceTools.requiredFor(name));
    }
  });

  test('AgentMode, ask and generation tools all expose root schemas', () async {
    SharedPreferences.setMockInitialValues({});
    final cfg = await AiConfig.load();
    addTearDown(cfg.dispose);
    final sp = await SharedPreferences.getInstance();
    final voice = SpeechConfig.fromPrefs(sp);
    final mode = AgentMode(
      clock: () => (nowMs: 0, lastUserAt: 0, lastAiAt: 0),
      askPoll: (_, __, {required multi}) async => '',
      fetchPage: (_, {required headers}) async =>
          (statusCode: 200, body: ''),
    );
    final chat = Chat(
      id: 'schema',
      persona: Persona(name: 'A', prompt: 'Be useful', color: 1)
        ..imageEnabled = true
        ..imageProvider = 'openai'
        ..imageModel = 'gpt-image-1'
        ..ttsEnabled = true,
    );
    final tools = [
      ...mode.tools(),
      askQuestionTool((_, __, {required multi}) async => ''),
      ...generationTools(
        chat,
        cfg: cfg,
        voice: voice,
        send: (_, {MsgKind kind = MsgKind.text, Map<String, dynamic>? data}) async =>
            null,
      ),
    ];
    expect(tools.map((tool) => tool.name), containsAll(['ask', 'generate_image', 'speak']));
    for (final tool in tools) {
      _expectRootSchema(tool);
    }
  });

  test('read_skill exposes a root schema', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    final chat = store.createChat('A', 'Be useful');
    await store.skills.importFromText(_skill);
    final tool = store.skillToolFor(chat);
    expect(tool, isNotNull);
    _expectRootSchema(tool!);
  });
}

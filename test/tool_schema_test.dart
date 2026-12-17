import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/ask_tool.dart';
import 'package:paradise/data/conversation/card_tool.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/human/hub.dart';
import 'package:paradise/data/human/tools/companion_schedule_tools.dart';
import 'package:paradise/data/models.dart';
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

  test('base and reminder tools expose root schemas',
      () async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final hub = await HumanHub.load(sp);
    final chat = Chat(
      id: 'schema',
      persona: Persona(name: 'A', prompt: 'Be useful', color: 1),
    );
    final tools = [
      askQuestionTool((_, __, {required multi}) async => ''),
      sendCardTool(send: (_, {kind = MsgKind.text, data}) async => null),
      ...companionRemindTools(
        chat: chat,
        hub: hub,
        nowMs: () => DateTime(2026, 12, 15, 10).millisecondsSinceEpoch,
      ),
    ];
    expect(tools.map((tool) => tool.name),
        containsAll(['ask', 'remind', 'send_card']));
    expect(tools.map((tool) => tool.name), isNot(contains('speak')));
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

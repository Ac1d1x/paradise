import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/human/memory.dart';

void main() {
  test('human settings ignore unknown retired fields and serialize cleanly', () {
    final settings = HumanSettings.fromJson({
      'enabled': false,
      'transferCards': false,
      'typoProb': 0.9,
      'stageMode': 'milestone',
      'seed': 42,
      'mcp': [
        {'id': 'old'}
      ],
      'perms': {'memory': 'deny'},
      'brDefaultMs': 777,
    });
    expect(settings.enabled, isFalse);
    expect(settings.transferCards, isFalse);
    expect(settings.pauseBaseMs, 777);
    expect(settings.inboundDebounceMs, 1500);

    final json = settings.toJson();
    for (final retired in const [
      'wallet',
      'typoProb',
      'stageMode',
      'seed',
      'mcp',
      'perms',
      'br',
      'brDefaultMs',
      'randomRange',
    ]) {
      expect(json.containsKey(retired), isFalse, reason: retired);
    }
  });

  test('the inbound debounce is clamped to the supported range', () {
    expect(HumanSettings.fromJson({'inboundDebounceMs': -10}).inboundDebounceMs,
        0);
    expect(HumanSettings.fromJson({'inboundDebounceMs': 9000}).inboundDebounceMs,
        4000);
  });

  test('modern presets write only live feel fields', () {
    final s = HumanSettings()..toolsEnabled = false;
    expect(presetOf(s), HumanPreset.natural);
    applyPreset(s, HumanPreset.crisp);
    expect(s.inboundDebounceMs, 0);
    expect(s.pauseBaseMs, 320);
    expect(s.toolsEnabled, isFalse);
    expect(presetOf(s), HumanPreset.crisp);
    s.replyDelayMs++;
    expect(presetOf(s), HumanPreset.custom);
  });

  test('legacy memory list migrates seamlessly into external Markdown docs', () {
    final mem = ExternalMemory();
    final imported = mem.importAny([
      {
        'id': 'old1',
        'type': 'preference',
        'content': 'likes tea',
        'createdAt': 1,
        'lastAccess': 1,
      },
      {
        'id': 'old2',
        'type': 'event',
        'content': 'watched rain together',
        'chatId': 'c1',
      },
      {
        'id': 'old3',
        'type': 'event',
        'content': 'forgotten detail',
        'forgotten': true,
      },
    ], overwrite: true);
    expect(imported, 2);
    expect(mem.globalProfile, '- likes tea');
    expect(mem.roleNoteOf('c1'), '- watched rain together');
    expect(mem.roleNoteOf('c2'), isEmpty);
    final prompt = mem.buildStaticPrompt('c1');
    expect(prompt, contains('likes tea'));
    expect(prompt, contains('watched rain together'));
    expect(prompt, isNot(contains('forgotten detail')));
  });

  test('external memory isolates roles, keeps monologues visible, and caps size',
      () {
    final mem = ExternalMemory();
    mem.setGlobalProfile('Calls themselves Alex.');
    mem.setRoleNote('c1', 'Shared late-night coding session.');
    mem.setMonologue('c1', 'Feels warm and a bit sleepy.');
    mem.setRoleNote('c2', 'Met at a bookshop.');

    expect(mem.buildStaticPrompt('c1'), contains('Shared late-night coding'));
    expect(mem.buildStaticPrompt('c1'), contains('Feels warm and a bit sleepy.'));
    expect(mem.buildStaticPrompt('c1'), isNot(contains('bookshop')));

    mem.setGlobalProfile('x' * 5000);
    expect(mem.globalProfile.length, ExternalMemory.maxGlobalChars);
  });

  test('v2 external memory round-trips through JSON backup cleanly', () {
    final mem = ExternalMemory()
      ..setGlobalProfile('- Night owl')
      ..setRoleNote('c1', '- Promised to watch Dune')
      ..setMonologue('c1', 'Looking forward to movie night.')
      ..setCursor('c1', 'm42', now: 12345);
    final encoded = jsonDecode(jsonEncode(mem.toJson()));
    final restored = ExternalMemory();
    expect(restored.importAny(encoded, overwrite: true), 3);
    expect(restored.globalProfile, '- Night owl');
    expect(restored.roleNoteOf('c1'), '- Promised to watch Dune');
    expect(restored.monologueOf('c1'), 'Looking forward to movie night.');
    expect(restored.cursorOf('c1'), 'm42');
  });
}

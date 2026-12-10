import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/human/memory.dart';

void main() {
  test('old human settings load silently and drop retired fields', () {
    final settings = HumanSettings.fromJson({
      'enabled': false,
      'wallet': false,
      'typoProb': 0.9,
      'particleProb': 0.9,
      'splitProb': 0.9,
      'humanScore': 1,
      'annoyScore': 5,
      'satisfaction': 1,
      'autoRate': false,
      'serverUrl': 'https://old.example',
      'deviceId': 'device',
      'brDefaultMs': 777,
    });
    expect(settings.enabled, isFalse);
    expect(settings.transferCards, isFalse,
        reason: 'the old wallet switch only controls transfer-card exposure');
    expect(settings.brDefaultMs, 777);
    expect(settings.inboundDebounceMs, 1500);
    expect(settings.stageMode, StageMode.personaOnly);

    final json = settings.toJson();
    for (final retired in const [
      'wallet',
      'typoProb',
      'particleProb',
      'splitProb',
      'humanScore',
      'annoyScore',
      'satisfaction',
      'autoRate',
      'serverUrl',
      'deviceId',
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
    final s = HumanSettings()
      ..toolsEnabled = false
      ..mcp = [
        {'id': 'server', 'name': 'keep me'}
      ];
    expect(presetOf(s), HumanPreset.natural);
    applyPreset(s, HumanPreset.crisp);
    expect(s.inboundDebounceMs, 0);
    expect(s.brDefaultMs, 320);
    expect(s.toolsEnabled, isFalse);
    expect(s.mcp.single['name'], 'keep me');
    expect(presetOf(s), HumanPreset.crisp);
    s.replyDelayMs++;
    expect(presetOf(s), HumanPreset.custom);
  });

  test('old memory rows without a chat id stay global', () {
    final bank = MemoryBank();
    bank.importJson([
      {
        'id': 'old',
        'type': 'preference',
        'content': 'likes tea',
        'createdAt': 1,
        'lastAccess': 1,
      }
    ], overwrite: true);
    expect(bank.items.single.chatId, isNull);
    expect(bank.forContext('tea', chatId: 'c1'), hasLength(1));
    expect(bank.toJson().single.containsKey('chatId'), isFalse);
  });

  test('memory is isolated per role and near-duplicates strengthen in scope',
      () {
    final bank = MemoryBank();
    bank.write(MemType.preference, 'likes green tea', chatId: 'c1', now: 1);
    bank.write(MemType.preference, 'likes green tea', chatId: 'c2', now: 2);
    expect(bank.items, hasLength(2));

    final before = bank.items.first.weight;
    bank.write(MemType.preference, 'likes green tea!', chatId: 'c1', now: 3);
    expect(bank.items, hasLength(2));
    expect(bank.items.first.weight, greaterThan(before));
    expect(bank.read(query: 'tea', chatId: 'c1'), hasLength(1));
    expect(bank.read(query: 'tea', chatId: 'c2'), hasLength(1));
    expect(bank.read(query: 'tea'), isEmpty);
  });

  test('the injected memory block obeys one character budget', () {
    final bank = MemoryBank();
    for (var i = 0; i < 30; i++) {
      bank.write(MemType.event, 'memory number $i ' * 4, now: i);
    }
    final picked = bank.forContext('memory', maxChars: 300);
    expect(picked, isNotEmpty);
    final used = picked.fold<int>(
        0, (sum, item) => sum + item.content.length + 24);
    expect(used, lessThanOrEqualTo(300));
  });

  test('backup memory import accepts the old shape and keeps its ids', () {
    final raw = jsonDecode('''
      [{"id":"m1","type":"event","content":"old fact","createdAt":1,"lastAccess":2}]
    ''') as List;
    final bank = MemoryBank();
    bank.importJson(raw, overwrite: true);
    expect(bank.byId('m1')!.content, 'old fact');
    expect(bank.byId('m1')!.chatId, isNull);
  });
}

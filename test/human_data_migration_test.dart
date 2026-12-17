import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/human_models.dart';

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

}

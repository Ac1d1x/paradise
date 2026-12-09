import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pre-schema settings and legacy key migrate idempotently', () async {
    SharedPreferences.setMockInitialValues({
      'ai.settings': jsonEncode({
        'providers': [
          {'id': 'custom', 'kind': 'openai-compatible'}
        ],
        'chain': [
          {'id': 'node', 'providerId': 'custom', 'modelId': 'old-model'}
        ],
      }),
      'paradise.key.custom': 'legacy-secret',
    });

    final initial = await AiConfig.load();
    addTearDown(initial.dispose);
    expect(initial.providerOf('custom')?.kind, ProviderKind.openaiChat);
    expect(initial.settings.chain.single.modelId, 'old-model');
    expect(initial.settings.toJson()['schema'], AiSettings.schemaVersion);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('paradise.key.custom'), isNull);
    final pool = prefs.getString('paradise.keys.custom')!;
    expect(jsonDecode(pool), [
      {
        'id': 'k1',
        'label': '\u9ed8\u8ba4',
        'secret': 'legacy-secret',
        'enabled': true
      }
    ]);

    await prefs.setString('paradise.key.custom', 'legacy-secret');
    SharedPreferences.resetStatic();
    final restored = await AiConfig.load();
    addTearDown(restored.dispose);
    expect(restored.keysOf('custom').single.id, 'k1');
    expect(restored.keyOf('custom'), 'legacy-secret');
    expect(
        (await SharedPreferences.getInstance())
            .getString('paradise.keys.custom'),
        pool);
  });
}

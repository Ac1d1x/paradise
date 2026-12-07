import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('image settings survive reloading AiConfig from preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final config = await AiConfig.load();
    addTearDown(config.dispose);
    config.update((settings) => settings.copyWith(
          imageProviderId: 'openai',
          imageModelId: 'gpt-image-1',
          imageSize: '1536x1024',
        ));
    config.setHistoryImages(0);

    SharedPreferences.resetStatic();
    final restored = await AiConfig.load();
    addTearDown(restored.dispose);

    expect(restored.settings.imageProviderId, 'openai');
    expect(restored.settings.imageModelId, 'gpt-image-1');
    expect(restored.settings.imageSize, '1536x1024');
    expect(restored.settings.historyImages, 0);
  });

  test('malformed image settings fall back without dropping other settings', () {
    final defaults = defaultAiSettings();
    final settings = sanitizeAiSettings({
      'imageProviderId': [],
      'imageModelId': 17,
      'imageSize': false,
      'historyImages': '12',
      'temperature': 0.6,
    });

    expect(settings.imageProviderId, defaults.imageProviderId);
    expect(settings.imageModelId, defaults.imageModelId);
    expect(settings.imageSize, defaults.imageSize);
    expect(settings.historyImages, defaults.historyImages);
    expect(settings.temperature, 0.6);
  });

  test('stored image history is clamped to the supported range', () {
    expect(sanitizeAiSettings({'historyImages': -1}).historyImages, 0);
    expect(
      sanitizeAiSettings({'historyImages': maxHistoryImages + 1}).historyImages,
      maxHistoryImages,
    );
  });
}

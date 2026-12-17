import 'ai/schema.dart';
import 'image_gen_config.dart';
import 'models.dart';
import 'speech_config.dart';

/// Resolves image generation for one chat.
class GenPrefs {
  const GenPrefs({
    required this.imageOn,
    required this.imageProviderId,
    required this.imageModelId,
    required this.imageSize,
  });

  final bool imageOn;
  final String imageProviderId;
  final String imageModelId;
  final String imageSize;

  bool get imageReady =>
      imageOn && imageProviderId.isNotEmpty && imageModelId.isNotEmpty;

  Provider? imageProvider(AiGatewaySettings settings) =>
      imageProviderId.isEmpty ? null : findProvider(settings, imageProviderId);
}

GenPrefs genPrefsFor(
  Chat c,
  AiGatewaySettings settings, {
  ImageGenConfig? imageGen,
}) {
  final p = c.persona;

  final imgProvider = p.imageProvider.trim().isNotEmpty
      ? p.imageProvider.trim()
      : (imageGen?.providerId ?? '');
  final imgModel = p.imageModel.trim().isNotEmpty
      ? p.imageModel.trim()
      : (imageGen?.modelId ?? '');
  final imgSize = p.imageSize.trim().isNotEmpty
      ? p.imageSize.trim()
      : (imageGen?.size ?? ImageGenConfig.defaultSize);

  return GenPrefs(
    imageOn:
        p.imageEnabled && findProvider(settings, imgProvider)?.enabled == true,
    imageProviderId: imgProvider,
    imageModelId: imgModel,
    imageSize:
        imgSize.trim().isEmpty ? ImageGenConfig.defaultSize : imgSize.trim(),
  );
}

extension PersonaSpeech on SpeechConfig {
  AutoSpeak autoSpeakFor(Persona persona) {
    if (!ready) return AutoSpeak.off;
    return switch (persona.ttsAutoSpeak) {
      AutoSpeakOverride.inherit => autoSpeak,
      AutoSpeakOverride.on => AutoSpeak.all,
      AutoSpeakOverride.off => AutoSpeak.off,
    };
  }

  String voiceFor(Persona persona) {
    final custom = persona.ttsVoice.trim();
    return custom.isNotEmpty
        ? custom
        : engine == TtsEngine.api
            ? voice
            : '';
  }
}

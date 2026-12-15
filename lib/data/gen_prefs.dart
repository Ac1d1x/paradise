import 'ai/schema.dart';
import 'image_gen_config.dart';
import 'models.dart';
import 'speech_config.dart';

/// Resolves the generative side channels (image + speech) for one chat.
class GenPrefs {
  const GenPrefs({
    required this.imageOn,
    required this.imageProviderId,
    required this.imageModelId,
    required this.imageSize,
    required this.ttsOn,
    required this.ttsEngine,
    required this.ttsBaseUrl,
    required this.ttsModel,
    required this.ttsVoice,
    required this.ttsSpeed,
    required this.ttsInstructions,
    required this.ttsAuthStyle,
    required this.ttsApiKey,
    required this.ttsAutoSpeak,
  });

  final bool imageOn;
  final String imageProviderId;
  final String imageModelId;
  final String imageSize;

  final bool ttsOn;
  final TtsEngine ttsEngine;
  final String ttsBaseUrl;
  final String ttsModel;
  final String ttsVoice;
  final double ttsSpeed;
  final String ttsInstructions;
  final AuthMode ttsAuthStyle;
  final String ttsApiKey;
  final bool ttsAutoSpeak;

  bool get imageReady =>
      imageOn && imageProviderId.isNotEmpty && imageModelId.isNotEmpty;

  bool get ttsReady =>
      ttsOn && (ttsEngine == TtsEngine.system || ttsBaseUrl.isNotEmpty);

  Provider? imageProvider(AiGatewaySettings settings) =>
      imageProviderId.isEmpty ? null : findProvider(settings, imageProviderId);

  Provider get ttsProvider => Provider(
        id: 'speech',
        name: 'Speech',
        protocol: ApiProtocol.openaiChat,
        baseUrl: ttsBaseUrl,
        authMode: ttsAuthStyle,
        speechPath: '/audio/speech',
        builtIn: true,
      );
}

GenPrefs genPrefsFor(
  Chat c,
  AiGatewaySettings settings,
  SpeechConfig speech, {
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

  final baseUrl =
      p.ttsBaseUrl.trim().isNotEmpty ? p.ttsBaseUrl.trim() : speech.baseUrl;
  final model = p.ttsModel.trim().isNotEmpty ? p.ttsModel.trim() : speech.model;
  final voice = p.ttsVoice.trim().isNotEmpty ? p.ttsVoice.trim() : speech.voice;

  return GenPrefs(
    imageOn: p.imageEnabled &&
        findProvider(settings, imgProvider)?.enabled == true,
    imageProviderId: imgProvider,
    imageModelId: imgModel,
    imageSize: imgSize.trim().isEmpty ? ImageGenConfig.defaultSize : imgSize.trim(),
    ttsOn: p.ttsEnabled,
    ttsEngine: p.ttsEngine ?? speech.engine,
    ttsBaseUrl: baseUrl,
    ttsModel: model,
    ttsVoice: voice,
    ttsSpeed: speech.speed,
    ttsInstructions: speech.instructions,
    ttsAuthStyle: speech.authStyle,
    ttsApiKey: p.ttsBaseUrl.trim().isEmpty ? speech.apiKey : '',
    ttsAutoSpeak: p.ttsAutoSpeak,
  );
}

String genCapabilityBlock(GenPrefs prefs) {
  final lines = <String>[];
  if (prefs.imageReady) {
    lines.add(
      'You can draw: call generate_image with a detailed english prompt.',
    );
  }
  if (prefs.ttsReady) {
    lines.add(prefs.ttsEngine == TtsEngine.api
        ? 'You can speak: call speak to have a line read aloud in your own voice.'
        : 'You can speak: call speak to have a line read aloud by the device voice.');
  }
  if (lines.isEmpty) return '';
  return lines.join('\n');
}

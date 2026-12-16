import 'dart:convert';

import 'errors.dart';
import 'schema.dart';
import 'transport.dart';

/// Where a speech request goes for this provider.
///
/// OpenAI's default is `/audio/speech`. A gateway that re-homes the path
/// overrides it per provider, the same way the chat path is overridable.
String speechPathFor(HttpEndpoint provider) {
  final p = provider.speechPath.trim();
  return p.isEmpty ? '/audio/speech' : p;
}

/// Asks an OpenAI compatible endpoint to speak [text].
///
/// Returns the raw audio bytes plus the format they are in, so the player knows
/// whether it can hand them straight to the platform decoder or has to wrap
/// them. Nothing is written to disk here: the caller decides whether the audio
/// is a throwaway or a message that has to survive a restart.
Future<SpeechAudio> synthesize({
  required HttpEndpoint provider,
  required String apiKey,
  required String model,
  required String voice,
  required String text,
  String format = 'mp3',
  double speed = 1.0,
  String instructions = '',
  AiGatewaySettings? settings,
  AiCancel? cancel,
  TimeoutPolicy? timeoutPolicy,
  Iterable<String> secrets = const [],
}) async {
  final payload = <String, dynamic>{
    'model': model.trim().isEmpty ? 'tts-1' : model.trim(),
    'input': text,
    'voice': voice.trim().isEmpty ? 'alloy' : voice.trim(),
    'response_format': format,
    // the endpoint rejects a speed outside this window rather than clamping
    if (speed != 1.0) 'speed': speed.clamp(0.25, 4.0),
    // only the gpt-4o-mini-tts family understands this, the older ones ignore it
    if (instructions.trim().isNotEmpty) 'instructions': instructions.trim(),
  };

  final bytes = await postProviderBytes(
    provider,
    speechPathFor(provider),
    apiKey,
    body: payload,
    timeout: const Duration(seconds: 120),
    settings: settings,
    cancel: cancel,
    timeoutPolicy: timeoutPolicy,
    secrets: secrets,
  );
  if (bytes.isEmpty) {
    throw AiError(AiErrorKind.empty, 'The speech endpoint returned no audio.', 0);
  }
  // a json body under a 200 means the gateway explained a failure instead of
  // synthesising, and playing that json would be silence with no clue why
  if (_looksLikeJson(bytes)) {
    throw _jsonError(bytes, [apiKey, ...secrets]);
  }
  return SpeechAudio(bytes: bytes, format: format);
}

/// Audio bytes and the container they are in.
class SpeechAudio {
  const SpeechAudio({required this.bytes, required this.format});

  final List<int> bytes;
  final String format;

  /// The extension to give a file holding these bytes.
  String get extension => format == 'pcm' ? 'pcm' : format;

  String get mimeType => switch (format) {
        'mp3' => 'audio/mpeg',
        'opus' => 'audio/ogg',
        'aac' => 'audio/aac',
        'flac' => 'audio/flac',
        'wav' => 'audio/wav',
        'pcm' => 'audio/L16',
        _ => 'audio/mpeg',
      };
}

bool _looksLikeJson(List<int> bytes) {
  for (final b in bytes) {
    // skip leading whitespace before deciding
    if (b == 0x20 || b == 0x09 || b == 0x0a || b == 0x0d) continue;
    return b == 0x7b || b == 0x5b; // '{' or '['
  }
  return false;
}

AiError _jsonError(List<int> bytes, Iterable<String> secrets) {
  final decoded = safeParseJson(utf8.decode(bytes, allowMalformed: true));
  if (decoded != null) {
    final error = classifyStreamError(decoded, secrets: secrets);
    if (error != null) return error;
    final message = decoded['message'];
    if (message is String && message.trim().isNotEmpty) {
      return classifyStreamError({'error': message}, secrets: secrets)!;
    }
  }
  return const AiError(AiErrorKind.badRequest, 'The speech endpoint answered with json instead of audio.');
}

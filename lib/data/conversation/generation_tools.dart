import '../../core/speech.dart';
import '../../l10n/errors.dart';
import '../../l10n/x.dart';
import '../ai/errors.dart';
import '../ai/image_gen.dart';
import '../ai/schema.dart' show ApiKeyEntry, TtsEngine;
import '../ai_config.dart';
import 'message_files.dart';
import 'reply_tool.dart';
import '../gen_prefs.dart';
import '../image_gen_config.dart';
import '../models.dart';
import '../speech_config.dart';

Map<String, dynamic> _p(String type, String description) =>
    {'type': type, 'description': description};
String _str(Map<String, dynamic> args, String key) =>
    (args[key] ?? '').toString();

/// The drawing and speaking tools for [c], built from the role's own switches
/// and the module defaults.
List<HTool> generationTools(
  Chat c, {
  required AiConfig? cfg,
  required SpeechConfig? voice,
  ImageGenConfig? imageGen,
  required Future<Msg?> Function(String text,
          {MsgKind kind, Map<String, dynamic>? data})
      send,
  AiCancel? cancel,
}) {
  if (cfg == null || voice == null) return const [];
  final prefs = genPrefsFor(c, cfg.settings, voice, imageGen: imageGen);
  if (!prefs.imageReady && !prefs.ttsReady) return const [];

  final tools = <HTool>[];

  // -------------------------------------------------------------- drawing
  if (prefs.imageReady) {
    tools.add(HTool(
      'generate_image',
      'Generate an image from a self-contained English prompt (no chat memory). '
          'For charts, diagrams, or text-heavy visuals, use send_card (svg/html) instead.',
      {
        'prompt': _p('string', 'Detailed English visual description.'),
        'caption': _p('string', 'Optional caption.'),
        'size': _p('string',
            'Optional size (e.g. 1024x1024, 1536x1024); empty uses default.'),
      },
      (a) async {
        final prompt = _str(a, 'prompt').trim();
        if (prompt.isEmpty) return 'Error: prompt is required.';
        final provider = prefs.imageProvider(cfg.settings);
        if (provider == null || !provider.enabled) {
          return 'Error: the configured image provider is unavailable.';
        }
        final keys = cfg.usableKeys(provider.id);
        final slots = keys.isEmpty
            ? const <ApiKeyEntry?>[null]
            : <ApiKeyEntry?>[...keys];
        final retry = cfg.settings.retry;
        final rounds = retry.maxRetries.clamp(0, 10) + 1;
        final size = _str(a, 'size').trim();

        AiError? lastError;
        (GeneratedImage, List<int>)? result;
        for (var round = 0; round < rounds && result == null; round++) {
          if (round > 0 && retry.retryIntervalMs > 0) {
            await Future<void>.delayed(
                Duration(milliseconds: retry.retryIntervalMs));
          }
          if (cancel?.cancelled == true) return 'Interrupted.';
          var allKeyFatal = true;
          for (final key in slots) {
            if (cancel?.cancelled == true) return 'Interrupted.';
            try {
              result = await cfg.gateway.trackRequest(
                kind: 'image',
                provider: provider,
                model: prefs.imageModelId,
                keyLabel: key?.label ?? '',
                secret: key?.secret ?? '',
                cancel: cancel,
                request: () async {
                  final image = await generateImage(
                    provider: provider,
                    apiKey: key?.secret ?? '',
                    model: prefs.imageModelId,
                    prompt: prompt,
                    size: size.isEmpty ? prefs.imageSize : size,
                    settings: cfg.settings,
                    cancel: cancel,
                  );
                  final data = image.bytes ??
                      await downloadImage(image.url!, cancel: cancel);
                  if (data.isEmpty) {
                    throw AiError(AiErrorKind.empty, L10n.current.errorEmpty);
                  }
                  return (image, data);
                },
              );
              break;
            } catch (cause) {
              final err = toAiError(cause);
              lastError = err;
              if (err.kind == AiErrorKind.aborted) return 'Interrupted.';
              if (err.isRequestFatal) {
                return 'Error: ${describeErrorL10n(err)}';
              }
              if (!err.isKeyFatal) allKeyFatal = false;
            }
          }
          if (result == null && allKeyFatal) break;
        }
        if (result == null) {
          return 'Error: ${describeErrorL10n(lastError ?? AiError(AiErrorKind.empty, L10n.current.errorEmpty))}';
        }

        final (drawn, bytes) = result;
        final f = await chatDocumentFile('ai_images', 'drawing.png');
        await f.writeAsBytes(bytes);

        final revised = drawn.revisedPrompt?.trim() ?? '';
        final m =
            await send(_str(a, 'caption').trim(), kind: MsgKind.photo, data: {
          'path': f.path,
          'name': 'drawing.png',
          'size': bytes.length,
          if (revised.isNotEmpty) 'prompt': revised,
        });
        return m == null ? 'Interrupted.' : 'Picture sent to the user.';
      },
      required: ['prompt'],
    ));
  }

  // ------------------------------------------------------------- speaking
  if (prefs.ttsReady) {
    tools.add(HTool(
      'speak',
      'Speak a short line aloud (1-2 sentences, e.g. greeting/goodnight—not full replies). '
          'Set attach=true to also send a replayable voice card.',
      {
        'text': _p('string', 'Short line to speak.'),
        'voice': _p('string', 'Optional voice id override.'),
        'attach': _p('boolean', 'Also send a voice card (default false).'),
      },
      (a) async {
        final text = _str(a, 'text').trim();
        if (text.isEmpty) return 'Error: text is required.';
        final voiceId = _str(a, 'voice').trim();
        final wantVoice = voiceId.isEmpty ? prefs.ttsVoice : voiceId;
        final useApi = prefs.ttsEngine == TtsEngine.api;

        TtsEndpoint? endpoint;
        if (useApi) {
          if (prefs.ttsBaseUrl.isEmpty) {
            return 'Error: no speech endpoint is configured.';
          }
          endpoint = TtsEndpoint(
            provider: prefs.ttsEndpoint,
            apiKey: prefs.ttsApiKey,
            settings: cfg.settings,
            gateway: cfg.gateway,
          );
        }

        Msg? card;
        if (a['attach'] == true && useApi) {
          try {
            final audio = await endpoint!.requestAudio(
              model: prefs.ttsModel,
              voice: wantVoice,
              text: text,
              speed: prefs.ttsSpeed,
              instructions: prefs.ttsInstructions,
              cancel: cancel,
            );
            final f =
                await chatDocumentFile('ai_voice', 'voice.${audio.extension}');
            await f.writeAsBytes(audio.bytes);
            card = await send('', kind: MsgKind.music, data: {
              'path': f.path,
              'name': 'voice.${audio.extension}',
              'size': audio.bytes.length,
              'voice': true,
              'text': text,
            });
          } catch (_) {
            card = null;
          }
        }

        try {
          await SpeechService.instance.speak(
            text,
            engine: prefs.ttsEngine,
            endpoint: endpoint,
            voice: wantVoice,
            model: prefs.ttsModel,
            speed: prefs.ttsSpeed,
            instructions: prefs.ttsInstructions,
            cancel: cancel,
          );
        } catch (e) {
          return 'Error: could not speak ($e).';
        }
        return card == null
            ? 'Said out loud.'
            : 'Said out loud and left a voice card.';
      },
      required: ['text'],
    ));
  }

  return tools;
}

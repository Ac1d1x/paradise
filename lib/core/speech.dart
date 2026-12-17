import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../data/ai/schema.dart';
import '../data/ai/speech.dart';
import '../data/ai_config.dart';
import '../data/conversation/message_files.dart';
import '../data/gen_prefs.dart';
import '../data/models.dart';
import '../data/speech_config.dart';

/// Native audio operations. Each play future completes on stop or completion.
class SpeechOutput {
  FlutterTts? _tts;
  AudioPlayer? _player;
  bool _customVoice = false;

  Future<void> stop() async {
    await _tts?.stop();
    await _player?.stop();
  }

  Future<void> prepareSystem(String voice, double speed) async {
    final tts = _tts ??= FlutterTts();
    await tts.awaitSpeakCompletion(true);
    await tts.setSpeechRate((speed / 2).clamp(0.0, 1.0));
    if (_customVoice) {
      await tts.clearVoice();
      _customVoice = false;
    }
    if (voice.isEmpty) return;
    final voices = await tts.getVoices as List;
    for (final entry in voices.whereType<Map>()) {
      if (entry['name'] == voice) {
        await tts
            .setVoice({'name': voice, 'locale': entry['locale'] as String});
        _customVoice = true;
        break;
      }
    }
  }

  Future<void> speak(String text) async {
    if (await _tts!.speak(text) == 0) throw StateError('Speech failed');
  }

  Future<void> prepareFile(String path) async {
    final player = _player ??= AudioPlayer();
    await player.setFilePath(path);
  }

  Future<void> play() => _player!.play();
}

typedef SpeechPlayback = ({Msg? message, bool loading});

class SpeechService {
  SpeechService(this._output);
  static final instance = SpeechService(SpeechOutput());
  final SpeechOutput _output;
  final playback = ValueNotifier<SpeechPlayback?>(null);
  final _manuallyPlayed = Expando<bool>();
  final _pending = <Msg, Future<File>>{};
  int _generation = 0;
  Future<void> _stopping = Future.value();
  Chat? _chat;

  Future<void> stop() {
    _generation++;
    _chat = null;
    playback.value = null;
    return _stopping =
        _stopping.then((_) => _output.stop()).catchError((Object _) {});
  }

  void stopChat(String? id) {
    if (id != null && _chat?.id == id) unawaited(stop());
  }

  Future<void> preview(String text, SpeechConfig config, AiConfig? ai) =>
      _play([Msg(id: 'preview', out: false, text: text, time: 0)], config, ai);

  Future<void> toggle(
      Chat chat, Msg message, SpeechConfig config, AiConfig? ai) {
    _manuallyPlayed[message] = true;
    if (playback.value?.message == message) return stop();
    return _play([message], config, ai, chat: chat);
  }

  Future<void> autoPlay(Chat chat, Iterable<Msg> messages, SpeechConfig config,
      AiConfig? ai, bool Function() viewing) async {
    bool allowed(Msg message) {
      if (_manuallyPlayed[message] == true ||
          !viewing() ||
          message.out ||
          message.recalled ||
          message.service) {
        return false;
      }
      final mode = config.autoSpeakFor(chat.persona);
      if (message.isVoice) return mode != AutoSpeak.off;
      return mode == AutoSpeak.all &&
          message.kind == MsgKind.text &&
          message.text.trim().isNotEmpty;
    }

    final lines = messages.where(allowed).toList();
    if (lines.isEmpty) return;
    try {
      await _play(lines, config, ai, chat: chat, allowed: allowed);
    } catch (_) {
      // A failed automatic read leaves the delivered bubble available for retry.
    }
  }

  Future<void> _play(List<Msg> lines, SpeechConfig config, AiConfig? ai,
      {Chat? chat, bool Function(Msg)? allowed}) async {
    if (!config.ready) return;
    final stopped = stop();
    final generation = _generation;
    _chat = chat;
    bool current() => generation == _generation;
    try {
      for (final message in lines) {
        final engine = config.engine;
        bool active() =>
            current() &&
            config.ready &&
            config.engine == engine &&
            (allowed == null || allowed(message)) &&
            !message.recalled &&
            (chat == null || message.onChange != null);
        if (!active()) return;
        playback.value = (message: message, loading: true);
        await stopped;
        if (!active()) return;
        final text = message.isVoice ? message.voiceText : message.text.trim();
        final voice = chat == null
            ? (engine == TtsEngine.api ? config.voice : '')
            : config.voiceFor(chat.persona);
        File? temporary;
        try {
          if (engine == TtsEngine.system) {
            await _output.prepareSystem(voice, config.speed);
          } else {
            final File file;
            if (message.isVoice) {
              file = await _voiceFile(message, config, ai, voice);
            } else {
              file = await _synthesize(text, config, ai, voice, cache: false);
              temporary = file;
            }
            if (!active()) return;
            await _output.prepareFile(file.path);
          }
          if (!active()) return;
          playback.value = (message: message, loading: false);
          if (engine == TtsEngine.system) {
            await _output.speak(text);
          } else {
            await _output.play();
          }
        } finally {
          if (temporary != null) await _discard(temporary);
        }
      }
    } catch (_) {
      if (current()) rethrow;
    } finally {
      if (current()) {
        _chat = null;
        playback.value = null;
      }
    }
  }

  // Switching playback invalidates audio focus, not the in-flight cache fill.
  Future<File> _voiceFile(
      Msg message, SpeechConfig config, AiConfig? ai, String voice) {
    return _pending.putIfAbsent(message, () async {
      try {
        final path = message.data['path'] as String? ?? '';
        if (path.isNotEmpty && await File(path).exists()) return File(path);
        final file = await _synthesize(message.voiceText, config, ai, voice,
            cache: true);
        try {
          final size = await file.length();
          if (message.onChange == null || message.recalled) {
            throw StateError('Voice message was removed');
          }
          message.data
              .addAll({'path': file.path, 'size': size, 'name': 'voice.mp3'});
          return file;
        } catch (_) {
          await _discard(file);
          rethrow;
        }
      } finally {
        unawaited(_pending.remove(message));
      }
    });
  }

  Future<File> _synthesize(
      String text, SpeechConfig config, AiConfig? ai, String voice,
      {required bool cache}) async {
    final provider = config.endpoint;
    final key = config.apiKey;
    final model = config.model;
    Future<SpeechAudio> request() => synthesize(
        provider: provider,
        apiKey: key,
        model: model,
        voice: voice,
        text: text,
        speed: config.speed,
        instructions: config.instructions,
        settings: ai?.settings);
    final audio = await (ai?.gateway.trackRequest(
            kind: 'speech',
            provider: provider,
            model: model,
            secret: key,
            request: request) ??
        request());
    final name =
        'voice_${DateTime.now().microsecondsSinceEpoch}.${audio.extension}';
    final file = cache
        ? await chatDocumentFile('ai_voice', name)
        : File('${(await getTemporaryDirectory()).path}/$name');
    try {
      return await file.writeAsBytes(audio.bytes);
    } catch (_) {
      await _discard(file);
      rethrow;
    }
  }

  Future<void> _discard(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // The system may have evicted a temporary file already.
    }
  }
}

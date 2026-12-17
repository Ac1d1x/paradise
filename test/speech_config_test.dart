import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/gen_prefs.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/tool_center.dart';
import 'package:paradise/data/backup/backup.dart';
import 'package:paradise/data/speech_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('off takes precedence over a configured API and persists across restore',
      () async {
    SharedPreferences.setMockInitialValues({'speech.apiKey': 'local'});
    final sp = await SharedPreferences.getInstance();
    final speech = SpeechConfig.fromPrefs(sp);
    final report = BackupReport();
    speech.importBackup({
      'engine': 'off',
      'baseUrl': 'https://example.org',
      'autoSpeak': 'voiceOnly',
      'voiceBubbles': false,
    }, report);
    expect(report.ok, isTrue);
    final restored = SpeechConfig.fromPrefs(sp);
    expect(restored.ready, isFalse);
    expect(restored.exportBackup(), containsPair('engine', 'off'));
    expect(restored.exportBackup(), containsPair('autoSpeak', 'voiceOnly'));
    expect(restored.exportBackup(), containsPair('voiceBubbles', false));
    expect(restored.exportBackup(), isNot(contains('apiKey')));
  });
  test('legacy permissions are discarded on load and import', () async {
    SharedPreferences.setMockInitialValues(
        {'tools.perms.v1': '{"speak":"ask"}'});
    final tools = ToolCenter.load(await SharedPreferences.getInstance());
    expect(tools.loadReliable, isTrue);
    expect(tools.perms, isEmpty);
    tools.importBackup({'speak': 'ask', 'generate_image': 'ask'},
        overwrite: true);
    expect(tools.exportBackup(), {'generate_image': 'ask'});
  });

  test(
      'inheritance, legacy auto-play and explicit overrides respect the source',
      () async {
    SharedPreferences.setMockInitialValues({});
    final speech =
        SpeechConfig.fromPrefs(await SharedPreferences.getInstance());
    final persona = Persona(name: 'A', prompt: '', color: 0);
    expect(speech.allowsVoiceBubbles, isTrue);
    expect(speech.autoSpeakFor(persona), AutoSpeak.off);
    speech.setAutoSpeak(AutoSpeak.voiceOnly);
    expect(speech.autoSpeakFor(persona), AutoSpeak.voiceOnly);
    final legacy = Persona.fromJson({
      ...persona.toJson(),
      'ttsAutoSpeak': true,
      'ttsBaseUrl': 'old',
      'ttsEnabled': true,
      'ttsEngine': 'api',
      'ttsModel': 'old',
      'ttsVoice': 'A'
    });
    expect(speech.autoSpeakFor(legacy), AutoSpeak.all);
    expect(speech.voiceFor(legacy), 'A');
    expect(legacy.toJson(), isNot(contains('ttsBaseUrl')));
    speech.setEngine(TtsEngine.api);
    expect(speech.autoSpeakFor(legacy), AutoSpeak.off);
    speech.setBaseUrl('https://example.org');
    expect(speech.autoSpeakFor(legacy), AutoSpeak.all);
    expect(speech.voiceFor(persona), speech.voice);
    legacy.ttsAutoSpeak = AutoSpeakOverride.off;
    expect(
        speech.autoSpeakFor(Persona.fromJson(legacy.toJson())), AutoSpeak.off);
    speech.setEngine(TtsEngine.off);
    expect(speech.allowsVoiceBubbles, isFalse);
    expect(speech.autoSpeakFor(persona), AutoSpeak.off);
  });
}

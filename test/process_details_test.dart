import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/settings/store_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<StoreSettings> _settings([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  final prefs = await SharedPreferences.getInstance();
  return StoreSettings(
    prefs: prefs,
    notify: ({bool dataChanged = true}) {},
    backupDirty: () {},
  )..load();
}

Chat _chat({Persona? persona}) => Chat(
      id: 'chat',
      persona: persona ?? Persona(name: 'A', prompt: 'p', color: 0),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the process master switch gates both children', () async {
    final s = await _settings();
    final chat = _chat();
    s
      ..showThinking = true
      ..showToolCalls = true
      ..showProcessDetails = false;
    expect(s.showThinkingFor(chat), isFalse);
    expect(s.showToolCallsFor(chat), isFalse);

    s.showProcessDetails = true;
    expect(s.showThinkingFor(chat), isTrue);
    expect(s.showToolCallsFor(chat), isTrue);
    s.showThinking = false;
    expect(s.showThinkingFor(chat), isFalse);
    expect(s.showToolCallsFor(chat), isTrue);
  });

  test('role overrides use the same model in both pipelines', () async {
    final s = await _settings();
    s
      ..showProcessDetails = true
      ..showThinking = true
      ..showToolCalls = false;
    final overridden = _chat(
      persona: Persona(
        name: 'A',
        prompt: 'p',
        color: 0,
        processDetails: false,
        thinking: true,
        showToolCalls: true,
      ),
    );
    expect(s.showThinkingFor(overridden), isFalse);
    expect(s.showToolCallsFor(overridden), isFalse);

    final childOverride = _chat(
      persona: Persona(
        name: 'A',
        prompt: 'p',
        color: 0,
        thinking: false,
        showToolCalls: true,
      ),
    );
    expect(s.showThinkingFor(childOverride), isFalse);
    expect(s.showToolCallsFor(childOverride), isTrue);
  });

  test('enabling master switch auto-enables children when both were off',
      () async {
    final s = await _settings();
    final chat = _chat();
    expect(s.showProcessDetails, isFalse);
    expect(s.showThinking, isFalse);
    expect(s.showToolCalls, isFalse);

    s.setShowProcessDetails(true);
    expect(s.showProcessDetails, isTrue);
    expect(s.showThinking, isTrue);
    expect(s.showToolCalls, isTrue);
    expect(s.showThinkingFor(chat), isTrue);

    // Turning off one child and toggling master preserves the user choice.
    s.setShowToolCalls(false);
    s.setShowProcessDetails(false);
    s.setShowProcessDetails(true);
    expect(s.showThinking, isTrue);
    expect(s.showToolCalls, isFalse);
  });
}

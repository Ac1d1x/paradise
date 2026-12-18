import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/gen/l10n_en.dart';
import 'package:paradise/main.dart';
import 'package:paradise/ui/nav.dart' show appNav;
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t, [int ms = 600]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(Store, AiConfig)> boot() async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    final ai = await AiConfig.load();
    store.attachAi(ai);
    store.onboarded = true;
    return (store, ai);
  }

  testWidgets('AI settings renders flattened 2-tab Model Pool and Providers UI',
      (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final (store, ai) = await boot();
    ai.addProvider(const Provider(
      id: 'gw',
      name: 'My Gateway',
      protocol: ApiProtocol.openaiResponses,
      baseUrl: 'https://gw.example/v1',
      models: [ModelEntry(id: 'gpt-5', reasoning: true)],
    ));
    ai.importKeys('gw', 'sk-one\nsk-two');
    ai.addPoolEntry('gw', 'gpt-5', weight: 70);

    await t.pumpWidget(TgApp(store: store, ai: ai));
    await _settle(t);

    // Open Settings tab
    await t.tap(find.text('Settings').last);
    await _settle(t);

    // Open AI settings -> 2-tab layout (Model Pool / Providers)
    await t.tap(find.text('AI'));
    await _settle(t);

    expect(find.text('Model Pool'), findsOneWidget);
    expect(find.text('Providers'), findsOneWidget);
    expect(find.text('Sticky routing (prompt cache)'), findsOneWidget);
    await t.tap(find.text('Network and diagnostics (advanced)'));
    await _settle(t);
    expect(find.text('HTTP Auto Retry'), findsOneWidget);
    expect(find.text('gpt-5'), findsOneWidget);

    // Switch to Providers tab -> shows built-in free relay & custom gateway
    await t.tap(find.text('Providers'));
    await _settle(t);

    expect(find.text('Object2 Relay'), findsOneWidget);
    expect(find.text('My Gateway'), findsOneWidget);

    // Open My Gateway editor -> inline multi-key pool + bulk import
    await t.tap(find.text('My Gateway'));
    await _settle(t);

    expect(find.text('API Key Pool (2)'), findsOneWidget);
    expect(find.text('Bulk import keys (one per line)'), findsOneWidget);
    expect(find.text('Models (1)'), findsOneWidget);
  });

  testWidgets('Voice and context compaction settings open from Settings',
      (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final (store, ai) = await boot();
    await t.pumpWidget(TgApp(store: store, ai: ai));
    await _settle(t);

    await t.tap(find.text('Settings').last);
    await _settle(t);

    final l = AppLocalizationsEn();
    await t.tap(find.text(l.speechTitle));
    await _settle(t);
    expect(find.text(l.speechEngineHeader), findsOneWidget);
    expect(find.text(l.speechAutoSpeak), findsOneWidget);
    appNav.currentState!.pop();
    await _settle(t);

    expect(find.text(l.aiCompactionHeader), findsWidgets);
    await t.tap(find.text(l.aiCompactionHeader).last);
    await _settle(t);

    expect(find.text(l.aiCompactionHeader), findsWidgets);
  });
}

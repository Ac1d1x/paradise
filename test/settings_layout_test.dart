import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/gen/l10n_en.dart';
import 'package:paradise/main.dart';
import 'package:paradise/ui/human_widgets.dart';
import 'package:paradise/ui/tool_descriptions.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t, [int ms = 700]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _openSettings(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 2.75;
  final store = await Store.load();
  final ai = await AiConfig.load();
  store.attachAi(ai);
  store.onboarded = true;
  await t.pumpWidget(TgApp(store: store, ai: ai));
  await _settle(t);
  await t.tap(find.text('Settings').last);
  await _settle(t);
}

void main() {
  testWidgets('the settings root has four clear groups and a top-level tools entry',
      (t) async {
    await _openSettings(t);
    expect(find.text('Core and models'), findsOneWidget);
    expect(find.text('Companion and knowledge'), findsOneWidget);
    expect(find.text('Pluggable packs'), findsOneWidget);
    expect(find.text('General and data'), findsOneWidget);
    expect(find.text('Tools and MCP'), findsOneWidget);
  });

  testWidgets('the tools page lists resident and companion tools with descriptions',
      (t) async {
    await _openSettings(t);
    await t.tap(find.text('Tools and MCP'));
    await _settle(t);

    expect(find.text('Resident tools'), findsOneWidget);
    expect(find.text('Companion tools'), findsOneWidget);
    for (final tool in [...kCoreTools, ...kCompanionTools]) {
      expect(find.text(tool), findsOneWidget, reason: '$tool needs a row');
      expect(toolDescription(AppLocalizationsEn(), tool), isNotNull,
          reason: '$tool has no description');
    }
    for (final retired in const [
      'send_image',
      'send_video',
      'adjust_rating',
      'list_scheduled',
      'pin_message',
      'edit_message',
      'send_typo',
    ]) {
      expect(find.text(retired), findsNothing);
    }
  });
}

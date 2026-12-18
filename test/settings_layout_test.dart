import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/tool_center.dart' show kBaseTools;
import 'package:paradise/l10n/gen/l10n_en.dart';
import 'package:paradise/main.dart';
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
  testWidgets('the settings root has three peer-capability groups', (t) async {
    await _openSettings(t);
    expect(find.text('Models and speech'), findsOneWidget);
    expect(find.text('Memory and context'), findsOneWidget);
    expect(find.text('Capability modules'), findsOneWidget);
    expect(find.text('Display and system'), findsOneWidget);
    expect(find.text('Base tools'), findsOneWidget);
    expect(find.text('Humanize'), findsOneWidget);
    expect(find.text('Workspace'), findsOneWidget);
    expect(find.text('MCP extensions'), findsOneWidget);
    expect(find.text('Skills'), findsOneWidget);
    expect(find.text('Tools and MCP'), findsNothing);
  });

  testWidgets('global display defaults are grouped under appearance',
      (t) async {
    await _openSettings(t);
    await t.ensureVisible(find.text('Chat Appearance'));
    await _settle(t, 300);
    await t.tap(find.text('Chat Appearance'));
    await _settle(t);

    expect(find.text('Show process details'), findsOneWidget);
    expect(find.text('Markdown'), findsOneWidget);
    expect(find.textContaining('Individual characters can override them'),
        findsOneWidget);
  });

  testWidgets('the base tools page owns its switches and descriptions',
      (t) async {
    await _openSettings(t);
    await t.ensureVisible(find.text('Base tools'));
    await t.tap(find.text('Base tools'));
    await _settle(t);

    expect(find.text('Base tools'), findsWidgets);
    for (final tool in kBaseTools) {
      expect(find.textContaining(tool), findsWidgets,
          reason: '$tool needs a row');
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

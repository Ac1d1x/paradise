import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/core/theme.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/gen/l10n_en.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/main.dart';
import 'package:paradise/ui/ai_widgets.dart';
import 'package:paradise/ui/bubble.dart';
import 'package:paradise/ui/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t, [int ms = 500]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('showAiSelectOptional distinguishes dismiss from picking null',
      (t) async {
    ({double? value})? dismissedResult = (value: 9.0);
    ({double? value})? pickedNullResult;

    await t.pumpWidget(
      ThemeScope(
        controller: themeCtl,
        child: WidgetsApp(
          color: const Color(0xFF000000),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) =>
              PageRouteBuilder<T>(
            settings: s,
            pageBuilder: (c, _, __) => b(c),
          ),
          home: Builder(
            builder: (context) => Column(
              children: [
                GestureDetector(
                  onTap: () async {
                    dismissedResult = await showAiSelectOptional<double>(
                      context,
                      title: 'Pick temp',
                      value: 0.7,
                      options: const [
                        (value: null, label: 'Inherit', sub: null),
                        (value: 0.7, label: '0.70', sub: null),
                      ],
                    );
                  },
                  child: const Text('open-dismiss'),
                ),
                GestureDetector(
                  onTap: () async {
                    pickedNullResult = await showAiSelectOptional<double>(
                      context,
                      title: 'Pick temp',
                      value: 0.7,
                      options: const [
                        (value: null, label: 'Inherit', sub: null),
                        (value: 0.7, label: '0.70', sub: null),
                      ],
                    );
                  },
                  child: const Text('open-pick'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await _settle(t);

    // 1. Open and dismiss via Navigator pop (simulating barrier/back cancel).
    await t.tap(find.text('open-dismiss'));
    await _settle(t);
    expect(find.text('Inherit'), findsOneWidget);
    Navigator.of(t.element(find.text('Inherit'))).pop();
    await _settle(t);
    expect(dismissedResult, isNull);

    // 2. Open and explicitly select the null ("Inherit") option.
    await t.tap(find.text('open-pick'));
    await _settle(t);
    await t.tap(find.text('Inherit'));
    await _settle(t);
    expect(pickedNullResult, isNotNull);
    expect(pickedNullResult!.value, isNull);
  });

  testWidgets('BubbleView honors stripMarkdownInCharacterMode toggle',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    expect(store.stripMarkdownInCharacterMode, isFalse);

    final msg = Msg(
      id: 'm1',
      out: false,
      text: 'Hello **bold** world',
      time: DateTime(2026).millisecondsSinceEpoch,
    );

    Widget wrap() => ThemeScope(
          controller: themeCtl,
          child: StoreScope(
            store: store,
            child: WidgetsApp(
              color: const Color(0xFF000000),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('en'),
              pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) =>
                  PageRouteBuilder<T>(
                settings: s,
                pageBuilder: (c, _, __) => b(c),
              ),
              home: Center(
                child: BubbleView(
                  msg: msg,
                  tail: true,
                  topNear: false,
                  maxWidth: 320,
                ),
              ),
            ),
          ),
        );

    // Default: Markdown enabled -> **bold** is parsed, raw asterisks removed.
    await t.pumpWidget(wrap());
    await t.pump();
    final renderedMd = t
        .widgetList<RichText>(find.byType(RichText))
        .map((r) => r.text.toPlainText())
        .join(' ');
    expect(renderedMd, contains('Hello bold world'));
    expect(renderedMd, isNot(contains('**bold**')));

    // Disabled: raw plain text rendered as-is.
    store.setStripMarkdownInCharacterMode(true);
    await t.pumpWidget(wrap());
    await t.pump();
    final renderedPlain = t
        .widgetList<RichText>(find.byType(RichText))
        .map((r) => r.text.toPlainText())
        .join(' ');
    expect(renderedPlain, contains('Hello **bold** world'));
  });

  testWidgets('Auto backup interval label converts minutes to hours',
      (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    final ai = await AiConfig.load();
    store.attachAi(ai);
    store.onboarded = true;
    await store.setAutoBackup(mode: 'interval', intervalMin: 360);

    await t.pumpWidget(TgApp(store: store, ai: ai));
    await _settle(t);

    final l = AppLocalizationsEn();
    await t.tap(find.text('Settings').last);
    await _settle(t);
    final settingsScroll = find.descendant(
      of: find.byType(SettingsTab),
      matching: find.byType(Scrollable),
    );
    await t.drag(settingsScroll, const Offset(0, -500));
    await _settle(t);
    await t.tap(find.text(l.settingsData));
    await _settle(t);
    await t.drag(find.byType(ListView).last, const Offset(0, -400));
    await _settle(t);

    expect(find.text(l.autoBackupModeInterval(6)), findsOneWidget);
    expect(find.text(l.autoBackupModeInterval(360)), findsNothing);
  });
}

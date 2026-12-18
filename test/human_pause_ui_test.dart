import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/core/overlays.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/main.dart';
import 'package:paradise/ui/human_pages.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> settle(WidgetTester tester, [int ms = 700]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('behaviour page switches the pause calculation mode',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 2.75;
    final store = await Store.load();
    final ai = await AiConfig.load();
    store.attachAi(ai);
    store.onboarded = true;
    await tester.pumpWidget(TgApp(store: store, ai: ai));
    await settle(tester);

    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(TgRoute(builder: (_) => const HumanSettingsPage()));
    await settle(tester);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -420));
    await settle(tester, 300);
    final advanced = find.text('Advanced fine-tuning');
    await tester.ensureVisible(advanced);
    await settle(tester, 300);
    await tester.tap(advanced);
    await settle(tester);

    expect(find.text('Multiple bubbles'), findsWidgets);
    final pause = find.text('Pause calculation');
    await tester.ensureVisible(pause);
    expect(pause, findsOneWidget);
    expect(find.text('Estimate by length'), findsOneWidget);
    await tester.tap(pause);
    await settle(tester, 300);
    expect(store.human!.settings.pauseMode, 'fixed');
    expect(find.text('Fixed interval'), findsOneWidget);
  });
}

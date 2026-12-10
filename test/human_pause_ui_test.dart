import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> settle(WidgetTester tester, [int ms = 700]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('behaviour page switches the pause calculation mode', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 2.75;
    final store = await Store.load();
    final ai = await AiConfig.load();
    store.attachAi(ai);
    store.onboarded = true;
    await tester.pumpWidget(TgApp(store: store, ai: ai));
    await settle(tester);

    await tester.tap(find.text('Settings').last);
    await settle(tester);
    final human = find.text('Humanize');
    await tester.ensureVisible(human);
    await tester.tap(human);
    await settle(tester);
    final behaviour = find.text('Typing, randomness and recall');
    await tester.ensureVisible(behaviour);
    await tester.tap(behaviour);
    await settle(tester);

    expect(find.text('Multiple bubbles'), findsOneWidget);
    expect(find.text('Pause calculation'), findsOneWidget);
    expect(find.text('Estimate by length'), findsOneWidget);
    await tester.tap(find.text('Pause calculation'));
    await settle(tester, 300);
    expect(store.human!.settings.pauseMode, 'fixed');
    expect(find.text('Fixed interval'), findsOneWidget);
  });
}

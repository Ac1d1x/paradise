import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/core/overlays.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/human/memory.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/main.dart';
import 'package:paradise/ui/human_data_pages.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> settle(WidgetTester t, [int ms = 700]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<Store> boot(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 2.75;
  final store = await Store.load();
  final ai = await AiConfig.load();
  store.attachAi(ai);
  store.onboarded = true;
  await t.pumpWidget(TgApp(store: store, ai: ai));
  await settle(t);
  return store;
}

void main() {
  testWidgets('the first human settings screen is presets plus a few switches',
      (t) async {
    final store = await boot(t);
    await t.tap(find.text('Settings').last);
    await settle(t);
    await t.tap(find.text('Humanize'));
    await settle(t);

    expect(find.text('Quick feel'), findsOneWidget);
    expect(find.text('Natural'), findsOneWidget);
    expect(find.text('Crisp'), findsOneWidget);
    expect(find.text('Slow and gentle'), findsOneWidget);
    expect(find.text('Custom'), findsOneWidget);
    expect(find.text('Message collection wait'), findsWidgets);
    expect(find.text('Relationship stage'), findsOneWidget);
    expect(find.text('Advanced fine-tuning'), findsOneWidget);
    expect(find.text('Wallet'), findsNothing);
    expect(find.text('Server fallback'), findsNothing);

    await t.tap(find.text('Crisp'));
    await settle(t, 300);
    expect(store.human!.settings.inboundDebounceMs, 0);
    expect(store.human!.settings.brDefaultMs, 320);
    expect(presetOf(store.human!.settings), HumanPreset.crisp);
  });

  testWidgets('advanced keeps every real pacing control', (t) async {
    final store = await boot(t);
    await t.tap(find.text('Settings').last);
    await settle(t);
    await t.tap(find.text('Humanize'));
    await settle(t);
    await t.ensureVisible(find.text('Advanced fine-tuning'));
    await settle(t, 300);
    await t.tap(find.text('Advanced fine-tuning'));
    await settle(t);

    expect(find.text('Advanced fine-tuning'), findsWidgets);
    await t.drag(find.byType(Scrollable).last, const Offset(0, -420));
    await settle(t, 300);
    expect(find.text('Message collection wait'), findsWidgets);
    expect(find.text('Read time before the first bubble'), findsOneWidget);
    expect(find.text('Pause calculation'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await t.drag(find.byType(Scrollable).last, const Offset(0, -420));
      await settle(t, 200);
    }
    expect(find.text('Transfer and red-packet cards'), findsOneWidget);
    expect(find.text('Wallet'), findsNothing);
    store.human!.settings.inboundDebounceMs = 4000;
    store.human!.changed();
    await settle(t, 300);
    expect(store.human!.settings.inboundDebounceMs, 4000);
  });

  testWidgets('the memory library filters by role and global profile',
      (t) async {
    final store = await boot(t);
    final a = store.createChat('Ada', 'a');
    final b = store.createChat('Bea', 'b');
    store.human!.memory
      ..write(MemType.preference, 'Ada likes tea', chatId: a.id, now: 1)
      ..write(MemType.preference, 'Bea likes coffee', chatId: b.id, now: 2)
      ..write(MemType.preference, 'The user is left handed', now: 3);
    store.human!.changed();
    await settle(t);

    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(TgRoute(builder: (_) => const MemoryPage()));
    await settle(t);
    expect(find.text('Ada likes tea'), findsOneWidget);
    expect(find.text('Bea likes coffee'), findsOneWidget);
    expect(find.text('The user is left handed'), findsOneWidget);
    expect(find.text('All roles'), findsOneWidget);

    await t.tap(find.text('Showing'));
    await settle(t, 300);
    expect(find.text('Global profile'), findsWidgets);
    expect(find.text('Ada likes tea'), findsNothing);
    expect(find.text('The user is left handed'), findsOneWidget);
  });
}

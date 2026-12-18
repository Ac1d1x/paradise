import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/core/overlays.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/human/human_models.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/main.dart';
import 'package:paradise/ui/human_data_pages.dart';
import 'package:paradise/ui/recall_settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester t, [int ms = 700]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<Store> boot(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({});
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 2.75;
  final store =
      (await t.runAsync(() => Store.load(dbPath: inMemoryDatabasePath)))!;
  final ai = await AiConfig.load();
  store.attachAi(ai);
  store.onboarded = true;
  await t.pumpWidget(TgApp(store: store, ai: ai));
  await settle(t);
  return store;
}

void main() {
  testWidgets(
      'RecallSettingsPage controls retrieval and opens the card manager',
      (t) async {
    final store = await boot(t);
    await t.runAsync(() => store.saveRecallAtom(const RecallAtom(
        id: 'card',
        scope: 'global',
        kind: RecallKind.fact,
        text: 'Favorite tea',
        createdAt: 1,
        updatedAt: 1)));
    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await Scrollable.ensureVisible(t.element(target), alignment: 0.5);
      await settle(t, 250);
      await t.tap(target);
      await settle(t);
    }

    await tap('Settings');
    expect(find.text('BM25 · Top-4 · 1000'), findsOneWidget);
    await tap('Memory & Recall');
    expect(find.byType(RecallSettingsPage), findsOneWidget);
    expect(find.text('BM25 · CJK Bi-gram'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    await tap('New role access');
    await tap('Role only');
    expect(store.recallSettings.defaultAccess, MemoryAccess.isolated);
    await tap('Top-K');
    await tap('6');
    expect(store.recallSettings.topK, 6);
    await tap('Keep triggered lore across turns');
    await tap('Distill after compaction');
    expect(store.recallSettings.absorbWorldLore, isFalse);
    expect(store.recallSettings.autoDistillOnCompact, isFalse);
    await t.drag(find.byType(Scrollable).first, const Offset(0, 1200));
    await settle(t, 300);
    await tap('Enable memory');
    expect(store.recallSettings.enabled, isFalse);
    expect(find.text('Top-K'), findsNothing);
    await tap('Manage cards');
    expect(find.byType(MemoryPage), findsOneWidget);
    expect(find.text('Favorite tea'), findsOneWidget);
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.pop();
    await settle(t);
    await t.drag(find.byType(Scrollable).first, const Offset(0, 1200));
    await settle(t, 300);
    await tap('Enable memory');
    nav.pop();
    await settle(t);
    expect(find.text('BM25 · Top-6 · 1000'), findsOneWidget);
    await t.runAsync(() => store.shutdownForReplace());
  });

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
    expect(find.text('Custom'), findsOneWidget);
    expect(find.text('Relationship stage'), findsNothing);
    expect(find.text('Wallet'), findsNothing);
    expect(find.text('Server fallback'), findsNothing);

    await t.tap(find.text('Crisp'));
    await settle(t, 300);
    expect(store.human!.settings.inboundDebounceMs, 0);
    expect(store.human!.settings.pauseBaseMs, 320);
    expect(presetOf(store.human!.settings), HumanPreset.crisp);
  });

  testWidgets('advanced keeps every real pacing control', (t) async {
    final store = await boot(t);
    await t.tap(find.text('Settings').last);
    await settle(t);
    await t.tap(find.text('Humanize'));
    await settle(t);
    await t.ensureVisible(find.text('Custom'));
    await settle(t, 300);
    await t.tap(find.text('Custom'));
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

  testWidgets(
      'recall page shows global profile, role cards, and enabled monologue',
      (t) async {
    final store = await boot(t);
    final a = store.createChat('Ada', 'a');
    await t.runAsync(() async {
      await store.saveRecallProfile(
          RecallProfile('global', core: 'The user is left handed', version: 2));
      await store.saveRecallProfile(RecallProfile(a.id,
          core: 'Ada likes tea',
          monologue: 'Glad they stopped by tonight.',
          version: 2));
    });
    await settle(t);

    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(TgRoute(builder: (_) => MemoryPage(initialChatId: a.id)));
    await settle(t);
    expect(find.text('Ada likes tea'), findsOneWidget);
    expect(find.text('Inner monologue'), findsOneWidget);
    expect(find.text('Glad they stopped by tonight.'), findsOneWidget);
    await t.runAsync(() => store.shutdownForReplace());
  });
}

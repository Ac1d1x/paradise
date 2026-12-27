import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/recall/conversation_recall.dart';
import 'package:paradise/data/recall/recall_engine.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/recall/recall_settings.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/world_book/world_book.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

RecallAtom card(String id, String scope, String text,
        {List<String> triggers = const [], int version = 1}) =>
    RecallAtom(
        id: id,
        scope: scope,
        kind: RecallKind.fact,
        text: text,
        triggers: triggers,
        version: version,
        createdAt: 1,
        updatedAt: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<Store> boot() async {
    final store = await Store.load(dbPath: inMemoryDatabasePath);
    addTearDown(store.shutdownForReplace);
    return store;
  }

  test('missing keys use defaults and numeric settings stay in range', () {
    final settings = RecallSettings.fromJson(
        {'topK': 20, 'budgetChars': 1, 'distillBatchLimit': 120});
    expect(settings.topK, 8);
    expect(settings.budgetChars, 400);
    expect(settings.distillBatchLimit, 80);
    expect(settings.defaultAccess, MemoryAccess.full);
    expect(settings.autoDistill, isTrue);
    expect(settings.absorbsLore, isTrue);
    final fresh = const RecallSettings();
    expect(fresh.budgetChars, 1600);
    expect(fresh.roleAtomCap, 5000);
    expect(fresh.globalAtomCap, 5000);
    expect(fresh.topicAtomCap, 100);
    expect(fresh.idleUnloadMinutes, 12);
    final legacy = RecallSettings.fromJson({});
    expect(legacy.topicAtomCap, 100);
    final clamped = settings.copyWith(
        roleAtomCap: 200000,
        globalAtomCap: 0,
        topicAtomCap: 9999,
        idleUnloadMinutes: 120);
    expect(clamped.roleAtomCap, 100000);
    expect(clamped.globalAtomCap, 1);
    expect(clamped.topicAtomCap, 500);
    expect(clamped.idleUnloadMinutes, 60);
    final opposite =
        settings.copyWith(topK: 0, budgetChars: 9999, distillBatchLimit: 10);
    expect(opposite.topK, 1);
    expect(opposite.budgetChars, 6000);
    expect(opposite.distillBatchLimit, 20);
  });

  test('invalid preferences fail loadReliable and isolate the damaged slice',
      () async {
    SharedPreferences.setMockInitialValues(
        {'recall.settings': '{"enabled":"false"}', 'haptics': false});
    final store = await boot();
    expect(store.loadReliable, isFalse);
    expect(store.haptics, isFalse);
    expect(store.recallSettings.toJson(), const RecallSettings().toJson());
  });

  test('legacy human backups migrate inner-monologue ownership to recall',
      () async {
    SharedPreferences.setMockInitialValues({
      'human.settings.v2': jsonEncode({
        'enabled': true,
        'innerMonologueEnabled': false,
      }),
    });
    final store = await boot();
    expect(store.recallSettings.innerMonologueEnabled, isFalse);
    expect(
      jsonDecode((await SharedPreferences.getInstance())
          .getString('recall.settings')!)['innerMonologueEnabled'],
      isFalse,
    );
  });

  test('the default only applies to new roles without an explicit override',
      () async {
    final store = await boot();
    final old = store.createChat('Old', 'p');
    store.setRecallSettings(
        const RecallSettings(defaultAccess: MemoryAccess.isolated));
    expect(old.persona.memoryAccess, MemoryAccess.full);
    expect(store.createChat('New', 'p').persona.memoryAccess,
        MemoryAccess.isolated);
    expect(
        store
            .createChat('Override', 'p', memoryAccess: MemoryAccess.off)
            .persona
            .memoryAccess,
        MemoryAccess.off);
  });

  test(
      'a live engine applies score, trigger boost, short query gate and visible IDs',
      () async {
    final store = await boot();
    final chat = store.createChat('Ada', 'p');
    final engine = RecallEngine(store.recallStore!);
    await store.saveRecallAtom(card('a', chat.id, 'dark coffee'));
    await store.saveRecallAtom(
        card('b', chat.id, 'other words', triggers: ['coffee', '茶']));
    List<Object?> ids(String text, {Set<String> seen = const {}}) => engine
        .snapshot(chat, text, alreadyInjected: seen)
        .map((a) => a['id'])
        .toList();
    expect(ids('dark coffee'), ['b', 'a']);
    expect(ids('茶'), isEmpty);
    store.setRecallSettings(
        const RecallSettings(triggerBoost: 1, minQueryChars: 0, topK: 1));
    expect(ids('茶'), ['b']);
    expect(ids('dark coffee'), ['a']);
    expect(ids('dark coffee', seen: {'a'}), ['b']);
    store.setRecallSettings(const RecallSettings(minScore: 2));
    expect(ids('dark coffee'), ['b']);
    store.setRecallSettings(const RecallSettings(enabled: false));
    expect(ids('dark coffee'), isEmpty);
  });

  test('snapshots deduplicate only visible history and replay frozen text',
      () async {
    final store = await boot();
    final chat = store.createChat('Ada', 'p');
    final engine = RecallEngine(store.recallStore!);
    chat.persona.worldBookIds = ['b'];
    await store.saveRecallAtom(card('a', chat.id, 'dark coffee'));
    final world = WorldContext(beforeChar: [
      WorldHit(WorldBook(id: 'b', name: 'Cafe'),
          WorldEntry(id: 'e', content: 'garden')),
    ]);
    Future<Msg> send(String id, Set<String> visible) async {
      final message = Msg(
          id: id, out: true, text: 'dark coffee', time: chat.msgs.length + 1);
      chat.msgs.add(message);
      await prepareRecallSnapshot(chat, store.recallCoordinator.persistence,
          anchorId: id, world: world, visibleMessageIds: {...visible, id});
      return message;
    }

    final first = await send('u1', {});
    expect(
        engine
            .replay(chat, first,
                worldEntryActive: (bookId, entryId) =>
                    bookId == 'b' && entryId == 'e')
            .map((item) => item.id),
        ['a', 'world:b:e']);
    expect(
        engine
            .replay(chat, first, worldEntryActive: (_, __) => false)
            .map((item) => item.id),
        ['a']);
    final second = await send('u2', {'u1'});
    expect(second.data['recallSnapshot'], isEmpty);
    final third = await send('u3', {'u2'});
    expect(third.data['recallSnapshot'], first.data['recallSnapshot']);
    await store.saveRecallAtom(card('a', chat.id, 'new wording', version: 2));
    store.setRecallSettings(
        const RecallSettings(absorbWorldLore: false, minScore: 8));
    expect(engine.replay(chat, first).single.text, 'dark coffee');
    store.setRecallSettings(const RecallSettings(enabled: false));
    expect(engine.replay(chat, first), isEmpty);
    expect((await send('u4', {})).data.containsKey('recallSnapshot'), isFalse);
  });

  test(
      'role, global and eligible lore share the same character and result limits',
      () async {
    final store = await boot();
    final chat = store.createChat('Ada', 'p');
    final engine = RecallEngine(store.recallStore!);
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      await store.saveRecallAtom(card(
          id, id == 'b' ? globalRecallScope : chat.id, '🌱' * 190,
          triggers: ['garden']));
    }
    final book = WorldBook(id: 'book', name: 'Garden');
    final hits = [
      WorldEntry(id: 'blue', content: 'sky', constant: true),
      WorldEntry(id: 'group', content: 'sky', inclusionGroup: 'x'),
      WorldEntry(id: 'depth', content: 'sky', position: EntryPosition.atDepth),
      WorldEntry(id: 'long', content: 'x' * 21),
      WorldEntry(id: 'short', content: 'y' * 20),
    ].map((entry) => WorldHit(book, entry));
    Iterable<Object?> ids() =>
        engine.snapshot(chat, 'garden', worldHits: hits).map((a) => a['id']);
    expect(ids(), ['a', 'b', 'c', 'd']);
    store.setRecallSettings(const RecallSettings(topK: 8));
    expect(ids(),
        ['a', 'b', 'c', 'd', 'e', 'world:book:long', 'world:book:short']);
    store.setRecallSettings(const RecallSettings(budgetChars: 400));
    expect(ids(), ['a', 'b', 'world:book:short']);
    store.setRecallSettings(
        const RecallSettings(budgetChars: 400, absorbWorldLore: false));
    expect(ids(), ['a', 'b']);
  });

  test('lowering either cap prevents growth while preserving edits and deletes',
      () async {
    final store = await boot();
    final chat = store.createChat('Ada', 'p');
    for (final scope in [chat.id, globalRecallScope]) {
      store.setRecallSettings(const RecallSettings());
      await store.saveRecallAtom(card('a-$scope', scope, 'first'));
      final second = card('b-$scope', scope, 'second');
      await store.saveRecallAtom(second);
      store.setRecallSettings(
          const RecallSettings(roleAtomCap: 1, globalAtomCap: 1));
      await expectLater(store.saveRecallAtom(card('c-$scope', scope, 'third')),
          throwsStateError);
      await store.saveRecallAtom(card('a-$scope', scope, 'edited', version: 2));
      await store.deleteRecallAtom(second);
      expect(store.recallStore!.atoms(scope).single.text, 'edited');
    }
  });
}

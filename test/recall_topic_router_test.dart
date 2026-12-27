import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/db.dart' show ChatDb;
import 'package:paradise/data/models.dart';
import 'package:paradise/data/recall/memory_gardener.dart';
import 'package:paradise/data/recall/recall_distill_result.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/recall/recall_settings.dart';
import 'package:paradise/data/recall/recall_store.dart';
import 'package:paradise/data/recall/recall_topic_router.dart';
import 'package:paradise/data/recall/recall_vector_store.dart';
import 'package:paradise/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/ai_fixture.dart';

class _ScriptedClient implements ProtocolClient {
  _ScriptedClient(this.handler);

  final String Function(ModelRequest req) handler;
  final requests = <ModelRequest>[];

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    requests.add(req);
    yield StreamChunk.text(handler(req));
  }
}

RecallAtom card(String id, String scope, String text,
        {String? topicId,
        List<String> triggers = const [],
        int version = 1,
        bool alwaysOn = false}) =>
    RecallAtom(
        id: id,
        scope: scope,
        kind: RecallKind.fact,
        text: text,
        triggers: triggers,
        topicId: topicId,
        alwaysOn: alwaysOn,
        version: version,
        createdAt: 1,
        updatedAt: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  RecallTopicRouter makeRouter(RecallStore store, RecallVectorStore vectors,
          {Future<List<double>> Function(String)? embedText}) =>
      RecallTopicRouter(
        store: store,
        vectors: vectors,
        modelTag: 'test-model',
        dimension: 512,
        minCosine: 0.55,
      )..embedText = embedText;

  Future<List<VectorInput>> seedVectors(
      RecallVectorStore vectors, RecallStore store, List<VectorInput> items,
      {String modelTag = 'test-model'}) async {
    final saved = await vectors.saveBatch(items,
        modelTag: modelTag, nowMs: 2);
    expect(saved, items.length);
    return items;
  }

  VectorInput vec(String atomId, RecallAtom atom, int index) =>
      (atom: atom, vector: _basis(index));

  test('localDate renders yyyy-MM-dd for message timestamps', () {
    // 2026-12-27 00:00 UTC in seconds and millis.
    final seconds = DateTime.utc(2026, 12, 27).millisecondsSinceEpoch ~/ 1000;
    expect(MemoryGardener.localDateForTest(seconds), '2026-12-27');
    expect(
        MemoryGardener.localDateForTest(
            DateTime.utc(2026, 1, 5).millisecondsSinceEpoch),
        '2026-01-05');
    expect(
        MemoryGardener.localDateForTest(
            DateTime.utc(1970, 1, 1).millisecondsSinceEpoch),
        '1970-01-01');
  });

  test('distill transcript prefixes each message with its local date',
      () async {
    final store = await Store.load(dbPath: inMemoryDatabasePath);
    addTearDown(store.shutdownForReplace);
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'test-model');
    store.attachAi(ai);
    store.setCompaction(
        store.compaction.copyWith(providerId: 't', modelId: 'test-model'));
    final requests = <ModelRequest>[];
    protocolOverride = (_) => _ScriptedClient((req) {
          requests.add(req);
          if (req.system.contains('Update structured recall cards')) {
            return '{"atoms": []}';
          }
          return 'summary';
        });
    addTearDown(() => protocolOverride = null);

    final chat = store.createChat('Ada', 'p');
    final day = DateTime.utc(2026, 12, 25).millisecondsSinceEpoch ~/ 1000;
    chat.msgs.add(Msg(
        id: 'm1',
        out: true,
        text: 'I moved to Tianjin today',
        time: day));
    chat.msgs.add(Msg(
        id: 'm2',
        out: false,
        text: 'Noted, welcome to Tianjin!',
        time: day + 60));
    await store.saveRecallProfile(
        RecallProfile(chat.id, version: 1));
    final result = await store.distillRecallResult(chat, manual: true);
    expect(result.status, anyOf(RecallDistillStatus.updated,
        RecallDistillStatus.processed));
    final distillRequests = requests
        .where((r) => r.system.contains('Update structured recall cards'))
        .toList();
    expect(distillRequests, hasLength(1));
    final body = (distillRequests.single.messages.single.content.single
            as TextPart)
        .text;
    expect(body, contains('[2026-12-25] User: I moved to Tianjin today'));
    expect(body, contains('[2026-12-25] Ada: Noted, welcome to Tianjin!'));
  });

  test('distill keeps optional topicId and unsets alwaysOn on ended facts',
      () async {
    final store = await Store.load(dbPath: inMemoryDatabasePath);
    addTearDown(store.shutdownForReplace);
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'test-model');
    store.attachAi(ai);
    store.setCompaction(
        store.compaction.copyWith(providerId: 't', modelId: 'test-model'));
    final topic = RecallTopic(
        id: 'tp', scope: 'chat', name: 'Moves', updatedAt: 1);
    final chat = store.createChat('Ada', 'p');
    await store.recallStore!.saveTopic(
        RecallTopic(id: topic.id, scope: chat.id, name: topic.name, updatedAt: 1));
    await store.recallStore!
        .saveAtom(card('a1', chat.id, '2026-12-25: lived in Beijing',
            topicId: topic.id, triggers: ['Beijing'], alwaysOn: true));
    protocolOverride = (_) => _ScriptedClient((req) {
          if (req.system.contains('Update structured recall cards')) {
            return jsonEncode({
              'atoms': [
                {
                  'id': 'a1',
                  'scope': chat.id,
                  'text':
                      '2026-12-25: lived in Beijing\n2026-12-26: went to Tianjin',
                  'triggers': ['Beijing', 'Tianjin'],
                  'alwaysOn': false,
                  'topicId': topic.id,
                }
              ],
            });
          }
          return 'summary';
        });
    addTearDown(() => protocolOverride = null);
    chat.msgs.add(Msg(
        id: 'm1',
        out: true,
        text: 'This week I left Beijing and settled in Tianjin.',
        time: 1));
    await store.saveRecallProfile(RecallProfile(chat.id, version: 1));
    final result = await store.distillRecallResult(chat, manual: true);
    expect(result.status,
        anyOf(RecallDistillStatus.updated, RecallDistillStatus.processed),
        reason: 'distill must commit: ${result.error}');
    final atom = store.recallStore!.atom('a1');
    expect(atom, isNotNull,
        reason: 'a1 must survive distillation');
    expect(atom!.text, contains('2026-12-26: went to Tianjin'));
    expect(atom.topicId, topic.id);
    expect(atom.alwaysOn, isFalse);
    expect(atom.triggers, containsAll(['Beijing', 'Tianjin']));
  });

  test('distill tolerates a missing topicId and keeps the card ungrouped',
      () async {
    final store = await Store.load(dbPath: inMemoryDatabasePath);
    addTearDown(store.shutdownForReplace);
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'test-model');
    store.attachAi(ai);
    store.setCompaction(
        store.compaction.copyWith(providerId: 't', modelId: 'test-model'));
    final chat = store.createChat('Ada', 'p');
    protocolOverride = (_) => _ScriptedClient((req) {
          if (req.system.contains('Update structured recall cards')) {
            return jsonEncode({
              'atoms': [
                {
                  'id': 'new',
                  'scope': chat.id,
                  'text': 'likes oolong tea',
                  'triggers': ['oolong'],
                }
              ],
            });
          }
          return 'summary';
        });
    addTearDown(() => protocolOverride = null);
    chat.msgs.add(Msg(id: 'm1', out: true, text: 'tea', time: 1));
    await store.saveRecallProfile(RecallProfile(chat.id, version: 1));
    await store.distillRecallResult(chat, manual: true);
    final atoms = store.recallStore!.atoms(chat.id);
    expect(atoms, hasLength(1));
    expect(atoms.single.topicId, isNull);
  });

  test('centroids are L2 normalized from member card vectors', () async {
    final db = await ChatDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    await db.recall.load();
    await db.recall.saveTopic(
        RecallTopic(id: 't1', scope: 'chat', name: 'Tea', updatedAt: 1));
    final a = card('a1', 'chat', 'oolong', topicId: 't1');
    final b = card('a2', 'chat', 'green tea', topicId: 't1');
    await db.recall.saveAtom(a);
    await db.recall.saveAtom(b);
    await seedVectors(db.recallVectors, db.recall, [
      vec('a1', a, 0),
      vec('a2', b, 2),
    ]);
    final router = makeRouter(db.recall, db.recallVectors);
    final centroids = await router.centroids('chat');
    expect(centroids['t1'], isNotNull);
    final c = centroids['t1']!;
    var norm = 0.0;
    for (final v in c) {
      norm += v * v;
    }
    expect(norm, closeTo(1.0, 1e-6));
    // Average of e0 and e2: cosine with e0 must be 1/sqrt(2).
    final e0 = _basis(0);
    var dot = 0.0;
    for (var i = 0; i < 512; i++) {
      dot += c[i] * e0[i];
    }
    expect(dot, closeTo(1 / _sqrt2, 1e-6));
  });

  test('vector routing matches the closest warehouse above minCosine',
      () async {
    final db = await ChatDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    await db.recall.load();
    await db.recall.saveTopic(
        RecallTopic(id: 't1', scope: 'chat', name: 'Tea', updatedAt: 1));
    await db.recall.saveTopic(
        RecallTopic(id: 't2', scope: 'chat', name: 'Trips', updatedAt: 2));
    final a = card('a1', 'chat', 'oolong', topicId: 't1');
    final b = card('a2', 'chat', 'kyoto trip', topicId: 't2');
    await db.recall.saveAtom(a);
    await db.recall.saveAtom(b);
    await seedVectors(db.recallVectors, db.recall, [
      vec('a1', a, 0),
      vec('a2', b, 1),
    ]);
    final router = makeRouter(db.recall, db.recallVectors,
        embedText: (_) async => _basis(0));
    expect(await router.routeAtomToTopic(card('n1', 'chat', 'more tea')),
        't1');
    // Below threshold -> stays ungrouped.
    final weak = routerWithThreshold(router, 0.9);
    expect(await weak.routeAtomToTopic(card('n2', 'chat', 'more tea')), isNull);
  });

  test('no vectors degrade to lexical name/summary matching', () async {
    final db = await ChatDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    await db.recall.load();
    await db.recall.saveTopic(RecallTopic(
        id: 't1',
        scope: 'chat',
        name: '搬家记录',
        summary: '北京 天津 河北',
        updatedAt: 1));
    await db.recall.saveTopic(RecallTopic(
        id: 't2', scope: 'chat', name: '茶饮偏好', summary: '乌龙茶 绿茶', updatedAt: 2));
    final router = makeRouter(db.recall, db.recallVectors);
    expect(
        await router.matchTopicsForText('chat', '我从天津去了河北',
            db.recall.topics('chat')),
        't1');
    expect(
        await router.matchTopicsForText('chat', '喜欢喝绿茶和乌龙茶',
            db.recall.topics('chat')),
        't2');
    // Weak single-bigram evidence stays unmatched.
    expect(
        await router.matchTopicsForText('chat', '天气', db.recall.topics('chat')),
        isNull);
  });

  test('full-warehouse curation merges cards and keeps members within cap',
      () async {
    final db = await ChatDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    await db.recall.load();
    db.recall.readSettings =
        () => const RecallSettings(topicAtomCap: 20);
    await db.recall.saveTopic(
        RecallTopic(id: 't1', scope: 'chat', name: 'Moves', updatedAt: 1));
    // 20 members exactly at the cap (>= cap triggers curation).
    for (var i = 0; i < 20; i++) {
      await db.recall.saveAtom(
          card('a$i', 'chat', 'step $i', topicId: 't1', version: 1));
    }
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'test-model');
    final requests = <ModelRequest>[];
    protocolOverride = (_) => _ScriptedClient((req) {
          requests.add(req);
          // Merge pairs: 20 cards -> 10 timeline cards.
          final cards = jsonDecode((req.messages.single.content.single
                      as TextPart)
                  .text
                  .split('Cards:\n')
                  .last) as List;
          return jsonEncode({
            'cards': [
              for (var i = 0; i < cards.length; i += 2)
                {
                  'id': (cards[i] as Map)['id'],
                  'action': 'update',
                  'text':
                      'merged ${(cards[i] as Map)['id']} + ${(cards[i + 1] as Map)['id']}',
                },
              for (var i = 1; i < cards.length; i += 2)
                {
                  'id': (cards[i] as Map)['id'],
                  'action': 'delete',
                },
            ],
          });
        });
    addTearDown(() => protocolOverride = null);
    final curator = curatorFor(db.recall, ai);
    final ok = await curator.curateTopic(scope: 'chat', topicId: 't1');
    expect(ok, isTrue);
    expect(requests, hasLength(1));
    final members = db.recall.atomsByTopic('chat', 't1');
    expect(members, hasLength(10));
    expect(members.first.version, 2);
    expect(members.first.text, contains('merged'));
  });

  test('curation fissions an oversized warehouse into two sub-topics',
      () async {
    final db = await ChatDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    await db.recall.load();
    db.recall.readSettings =
        () => const RecallSettings(topicAtomCap: 20);
    await db.recall.saveTopic(
        RecallTopic(id: 'big', scope: 'chat', name: 'Big', updatedAt: 1));
    for (var i = 0; i < 20; i++) {
      await db.recall.saveAtom(
          card('a$i', 'chat', 'item $i', topicId: 'big', version: 1));
    }
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'test-model');
    protocolOverride = (_) => _ScriptedClient((req) {
          final cards = jsonDecode((req.messages.single.content.single
                      as TextPart)
                  .text
                  .split('Cards:\n')
                  .last) as List;
          final ids = [
            for (final c in cards) (c as Map)['id'] as String,
          ];
          return jsonEncode({
            'cards': [
              for (final id in ids)
                {'id': id, 'action': 'update', 'text': 'kept $id'},
            ],
            'split': [
              {
                'name': 'North',
                'summary': 'northern items',
                'atomIds': ids.take(10).toList(),
              },
              {
                'name': 'South',
                'summary': 'southern items',
                'atomIds': ids.skip(10).toList(),
              },
            ],
          });
        });
    addTearDown(() => protocolOverride = null);
    final curator = curatorFor(db.recall, ai);
    final ok = await curator.curateTopic(scope: 'chat', topicId: 'big');
    expect(ok, isTrue);
    final topics = db.recall.topics('chat');
    expect(topics.map((t) => t.name), containsAll(['North', 'South']));
    expect(topics.any((t) => t.id == 'big'), isFalse);
    final north = topics.firstWhere((t) => t.name == 'North');
    final south = topics.firstWhere((t) => t.name == 'South');
    expect(db.recall.atomsByTopic('chat', north.id), hasLength(10));
    expect(db.recall.atomsByTopic('chat', south.id), hasLength(10));
    // Every card survived the split with bumped versions.
    final all = db.recall.atoms('chat');
    expect(all, hasLength(20));
    expect(all.every((a) => a.version == 2), isTrue);
  });

  test('a concurrent version bump aborts curation without data loss',
      () async {
    final db = await ChatDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    await db.recall.load();
    db.recall.readSettings =
        () => const RecallSettings(topicAtomCap: 20);
    await db.recall.saveTopic(
        RecallTopic(id: 't1', scope: 'chat', name: 'W', updatedAt: 1));
    for (var i = 0; i < 20; i++) {
      await db.recall.saveAtom(
          card('a$i', 'chat', 'item $i', topicId: 't1', version: 1));
    }
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'test-model');
    protocolOverride = (_) => _ScriptedClient((req) {
          return jsonEncode({
            'cards': [
              {
                'id': 'a0',
                'action': 'update',
                'text': 'stale overwrite',
              },
            ],
          });
        });
    addTearDown(() => protocolOverride = null);
    // Bump every card behind the model's back: the curator's optimistic saves
    // must fail for stale members.
    final curator = curatorFor(db.recall, ai);
    final bumped = Future(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      for (var i = 0; i < 20; i++) {
        final atom = db.recall.atom('a$i')!;
        await db.recall.saveAtom(atom.copyWith(
            text: 'externally edited $i', version: atom.version + 1));
      }
    });
    final ok = await curator.curateTopic(scope: 'chat', topicId: 't1');
    await bumped;
    expect(ok, isFalse);
    // External edits survive; no stale overwrite landed.
    expect(db.recall.atom('a0')!.text, 'externally edited 0');
    expect(db.recall.topics('chat').single.id, 't1');
  });

  test('ungrouped buffer is sorted into new topics once it is large enough',
      () async {
    final db = await ChatDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    await db.recall.load();
    db.recall.readSettings =
        () => const RecallSettings(topicAtomCap: 100);
    for (var i = 0; i < 30; i++) {
      await db.recall.saveAtom(card('u$i', 'chat', 'loose note $i'));
    }
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'test-model');
    protocolOverride = (_) => _ScriptedClient((req) {
          final cards = jsonDecode((req.messages.single.content.single
                      as TextPart)
                  .text
                  .split('Cards:\n')
                  .last) as List;
          return jsonEncode({
            'topics': [
              {'name': 'Notes', 'summary': 'loose notes'},
            ],
            'assignments': [
              for (final c in cards)
                {'id': (c as Map)['id'], 'topicIndex': 0},
            ],
          });
        });
    addTearDown(() => protocolOverride = null);
    final curator = curatorFor(db.recall, ai);
    final ok = await curator.curateUngrouped('chat');
    expect(ok, isTrue);
    final topic = db.recall.topics('chat').single;
    expect(topic.name, 'Notes');
    expect(db.recall.atomsByTopic('chat', topic.id), hasLength(30));
    expect(db.recall.atomsByTopic('chat', null), isEmpty);
  });

  test('below the threshold neither curation path runs', () async {
    final db = await ChatDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    await db.recall.load();
    db.recall.readSettings =
        () => const RecallSettings(topicAtomCap: 100);
    await db.recall.saveTopic(
        RecallTopic(id: 't1', scope: 'chat', name: 'W', updatedAt: 1));
    await db.recall.saveAtom(card('a1', 'chat', 'one', topicId: 't1'));
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'test-model');
    protocolOverride = (_) => _ScriptedClient((_) => 'should not be called');
    addTearDown(() => protocolOverride = null);
    final curator = curatorFor(db.recall, ai);
    expect(await curator.curateTopic(scope: 'chat', topicId: 't1'), isFalse);
    expect(await curator.curateUngrouped('chat'), isFalse);
  });
}

const _sqrt2 = 1.4142135623730951;

List<double> _basis(int index) {
  final v = List<double>.filled(512, 0);
  v[index] = 1;
  return v;
}

RecallTopicRouter routerWithThreshold(RecallTopicRouter router, double min) =>
    RecallTopicRouter(
      store: router.storeForTest,
      vectors: router.vectorsForTest,
      modelTag: 'test-model',
      dimension: 512,
      minCosine: min,
    );

TopicCurator curatorFor(RecallStore store, AiConfig ai) => TopicCurator(
      store: store,
      router: RecallTopicRouter(
        store: store,
        vectors: null,
        modelTag: 'test-model',
        dimension: 512,
        minCosine: 0.55,
      ),
      targetFor: (config, _) => (
        provider: config.settings.providers
            .firstWhere((p) => p.id == 't'),
        modelId: 'test-model',
      ),
      ai: () => ai,
      nextId: (() {
        var n = 0;
        return () => 'cur-${n++}';
      })(),
      nowMs: () => 5,
      commit: (op) => op(),
    );

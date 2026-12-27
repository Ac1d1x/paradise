import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/recall/conversation_recall.dart';
import 'package:paradise/data/recall/embedding/embedder.dart';
import 'package:paradise/data/recall/embedding/native_vector_index.dart';
import 'package:paradise/data/recall/recall_engine.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/recall/recall_settings.dart';
import 'package:paradise/data/recall/recall_vector_store.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/world_book/world_book.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Deterministic random unit vectors.
final _rng = math.Random(20261227);

List<double> _unit(int dim, [int axis = -1]) {
  if (axis >= 0) {
    return List<double>.filled(dim, 0)..[axis] = 1;
  }
  final v = [for (var i = 0; i < dim; i++) _rng.nextDouble() * 2 - 1];
  final norm = math.sqrt(v.fold<double>(0, (s, x) => s + x * x));
  return [for (final x in v) x / norm];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('DartRecallVectorIndex', () {
    const dim = 32;
    late DartRecallVectorIndex index;
    setUp(() => index = DartRecallVectorIndex(dimension: dim));

    test('upsert, update, remove (swap-and-pop), clear and size', () {
      expect(index.upsert('a', 's1', _unit(dim)), 0);
      expect(index.upsert('b', 's1', _unit(dim)), 0);
      expect(index.upsert('c', 's2', _unit(dim)), 0);
      expect(index.size, 3);
      // In-place update keeps the size constant.
      expect(index.upsert('b', 's1', _unit(dim)), 0);
      expect(index.size, 3);
      // swap-and-pop remove keeps the remaining rows addressable.
      expect(index.remove('a'), 0);
      expect(index.remove('a'), -1);
      expect(index.size, 2);
      // After a swap, 'c' (which moved into a's slot) is still searchable.
      final hits = index.searchExactF32(_unit(dim, 0),
          scopes: {'s2'}, topK: 8, minCosine: -2);
      expect(hits, hasLength(1));
      index.clear();
      expect(index.size, 0);
      expect(index.remove('b'), -1);
    });

    test('scope filtering excludes other scopes completely', () {
      final q = _unit(dim);
      index.upsert('a', 's1', q);
      index.upsert('b', 's2', q);
      expect(
          index.searchExactF32(q, scopes: {'s1'}, topK: 8, minCosine: -2)
              .map((h) => h.atomId),
          ['a']);
      expect(
          index.searchTopK(q, scopes: {'s2'}, topK: 8, minCosine: -2)
              .map((h) => h.atomId),
          ['b']);
      expect(index.searchTopK(q, scopes: {}, topK: 8), isEmpty);
    });

    test('10,000 x 512: Int8 coarse Top64 + F32 rerank keeps Recall@4 >= 99%',
        () {
      const dim = 512;
      const count = 10000;
      final index = DartRecallVectorIndex(dimension: dim);
      final vectors = List<List<double>>.generate(count, (_) => _unit(dim));
      for (var i = 0; i < count; i++) {
        expect(index.upsert('v$i', 's', vectors[i]), 0);
      }
      expect(index.size, count);
      var recall4Sum = 0;
      double maxScoreDelta = 0;
      const queries = 20;
      for (var q = 0; q < queries; q++) {
        final query = _unit(dim);
        final exact = index.searchExactF32(query,
            scopes: {'s'}, topK: 4, minCosine: -2);
        final hybrid = index.searchTopK(query,
            scopes: {'s'}, coarseK: 64, topK: 4, minCosine: -2);
        final exactIds = exact.map((h) => h.atomId).toSet();
        final hybridIds = hybrid.map((h) => h.atomId).toSet();
        recall4Sum += exactIds.intersection(hybridIds).length;
        // The exact scores must match the brute-force dot product to 1e-5.
        for (final hit in exact) {
          final row = vectors[int.parse(hit.atomId.substring(1))];
          var dot = 0.0;
          for (var i = 0; i < dim; i++) {
            dot += row![i] * query[i];
          }
          maxScoreDelta = math.max(maxScoreDelta, (dot - hit.cosine).abs());
        }
      }
      final recallAt4 = recall4Sum / (queries * 4);
      expect(recallAt4, greaterThanOrEqualTo(0.99),
          reason: 'Recall@4 was $recallAt4 over $queries queries');
      expect(maxScoreDelta, lessThan(1e-5));
    });
  });

  group('resident store + hot path', () {
    Future<Store> boot() async {
      final store = await Store.load(dbPath: inMemoryDatabasePath);
      addTearDown(store.shutdownForReplace);
      return store;
    }

    RecallAtom card(String id, String scope, String text,
            {int version = 1}) =>
        RecallAtom(
            id: id,
            scope: scope,
            kind: RecallKind.preference,
            text: text,
            version: version,
            createdAt: 1,
            updatedAt: 1);

    test('5,000 cards: prepareRecallSnapshot walks FTS + resident index and '
        'keeps prompt-cache snapshots stable', () async {
      final store = await boot();
      final chat = store.createChat('Ada', 'p');
      store.setRecallSettings(const RecallSettings(
        retrievalMode: RecallRetrievalMode.hybrid,
        minCosine: 0.55,
      ));
      final vectors = store.recallCoordinator.persistence.recallVectors!;
      final recall = store.recallCoordinator.persistence.recall!;

      // Seed 5,000 cards with vectors. Card 0 is the semantic target; the
      // rest are noise. Every card gets committed atoms + vectors.
      const dim = 512;
      final target = _unit(dim, 0);
      await recall.saveAtom(card('target', chat.id, 'hot soy latte')); 
      for (var i = 0; i < 4999; i++) {
        await recall.saveAtom(card('n$i', chat.id, 'noise card $i'));
      }
      var now = 1;
      await vectors.saveBatch(
        [
          (atom: recall.atom('target')!, vector: target),
          for (var i = 0; i < 4999; i++)
            (atom: recall.atom('n$i')!, vector: _unit(dim)),
        ],
        modelTag: RecallEmbeddingRuntime.modelTag,
        nowMs: now++,
      );
      // Force the resident arena to build on first hot search.
      RecallEmbeddingRuntime.configureForTesting(
        loader: () async => _FixedEmbedder(target),
        idleTimeout: const Duration(minutes: 10),
      );

      final chat2 = store.chats.firstWhere((c) => c.id == chat.id);
      final anchor = Msg(
          id: 'u1', out: true, text: 'hot soy latte', time: 1);
      chat2.msgs.add(anchor);
      store.recallCoordinator.persistence.attach(chat2);
      final written = await prepareRecallSnapshot(chat2,
          store.recallCoordinator.persistence,
          anchorId: 'u1',
          world: WorldContext(),
          visibleMessageIds: {'u1'});
      expect(written, isTrue);
      final snapshot = anchor.data['recallSnapshot'] as List;
      expect(snapshot.map((item) => item['id']), contains('target'));
      // The resident arena must now be warm with the full 5,000 rows.
      expect(vectors.residentIndexSize, 5000);
      expect(vectors.lastSearchMicros, greaterThanOrEqualTo(0));

      // Prompt-cache stability: a second anchor with the same visible window
      // deduplicates against the first snapshot and stays byte-identical on
      // replay.
      final anchor2 = Msg(id: 'u2', out: true, text: 'hot soy latte', time: 2);
      chat2.msgs.add(anchor2);
      await prepareRecallSnapshot(chat2,
          store.recallCoordinator.persistence,
          anchorId: 'u2',
          world: WorldContext(),
          visibleMessageIds: {'u1', 'u2'});
      expect(anchor2.data['recallSnapshot'], isEmpty);
      final anchor3 = Msg(id: 'u3', out: true, text: 'hot soy latte', time: 3);
      chat2.msgs.add(anchor3);
      await prepareRecallSnapshot(chat2,
          store.recallCoordinator.persistence,
          anchorId: 'u3',
          world: WorldContext(),
          visibleMessageIds: {'u2', 'u3'});
      expect(anchor3.data['recallSnapshot'], snapshot);
    });
  });
}

class _FixedEmbedder implements Embedder {
  _FixedEmbedder(this.vector);
  final List<double> vector;
  bool alive = true;

  @override
  Future<List<double>> embed(String text,
          {int maxTokens = 512,
          Duration timeout = const Duration(seconds: 15)}) async =>
      vector;

  @override
  Future<List<List<double>>> embedBatch(List<String> texts,
          {int maxTokens = 512,
          Duration timeout = const Duration(seconds: 30)}) async =>
      [for (final _ in texts) vector];

  @override
  Future<void> unload() async {
    alive = false;
  }
}

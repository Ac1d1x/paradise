import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/db.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/recall/recall_vector_indexer.dart';
import 'package:paradise/data/recall/recall_vector_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  RecallVectorIndexer buildIndexer(
    dynamic recall,
    RecallVectorStore vectors, {
    required Future<List<double>> Function(String) embed,
    required Future<List<List<double>>?> Function(List<String>) embedBatch,
    required void Function() onChanged,
    required bool Function() enabled,
    int Function()? generation,
  }) =>
      RecallVectorIndexer(
        recall: recall,
        vectors: vectors,
        enabled: enabled,
        modelTag: () => 'test-model',
        modelGeneration: generation ?? (() => 1),
        ensureModel: () async {},
        embed: embed,
        embedBatch: embedBatch,
        nowMs: () => 3,
        onChanged: onChanged,
      );

  test('background indexing batches atoms through embedBatch', () async {
    final directory = await Directory.systemTemp.createTemp('recall-batch');
    addTearDown(() => directory.delete(recursive: true));
    final db = await ChatDb.open(path: '${directory.path}/chat.db');
    addTearDown(db.close);
    await db.recall.load();

    for (var i = 0; i < 5; i++) {
      await db.recall.saveAtom(RecallAtom(
        id: 'atom-$i',
        scope: 'chat',
        kind: RecallKind.preference,
        text: '偏好样本 $i',
        version: 1,
        createdAt: 1,
        updatedAt: 1,
      ));
    }
    final batchCalls = <List<String>>[];
    final singleCalls = <String>[];
    final indexer = buildIndexer(
      db.recall,
      db.recallVectors,
      embed: (text) async {
        singleCalls.add(text);
        return List<double>.filled(512, 0)..[0] = 1;
      },
      embedBatch: (texts) async {
        batchCalls.add(texts);
        return [
          for (final _ in texts) List<double>.filled(512, 0)..[0] = 1,
        ];
      },
      onChanged: () {},
      enabled: () => true,
    );

    await indexer.schedule();
    final rows = await db.recallVectors
        .loadValid(modelTag: 'test-model', dimension: 512);
    expect(rows, hasLength(5));
    expect(batchCalls, hasLength(1));
    expect(batchCalls.single, hasLength(5));
    expect(singleCalls, isEmpty);
    await indexer.stopAndDrain();
  });

  test('batch failure degrades to per-atom embed retries', () async {
    final directory = await Directory.systemTemp.createTemp('recall-batch-fb');
    addTearDown(() => directory.delete(recursive: true));
    final db = await ChatDb.open(path: '${directory.path}/chat.db');
    addTearDown(db.close);
    await db.recall.load();

    await db.recall.saveAtom(RecallAtom(
      id: 'atom',
      scope: 'chat',
      kind: RecallKind.preference,
      text: '降级样本',
      version: 1,
      createdAt: 1,
      updatedAt: 1,
    ));
    final indexer = buildIndexer(
      db.recall,
      db.recallVectors,
      embed: (_) async => List<double>.filled(512, 0)..[1] = 1,
      embedBatch: (_) async => throw StateError('batch unsupported'),
      onChanged: () {},
      enabled: () => true,
    );

    await indexer.schedule();
    final rows = await db.recallVectors
        .loadValid(modelTag: 'test-model', dimension: 512);
    expect(rows, hasLength(1));
    await indexer.stopAndDrain();
  });

  test('stale generation stops mid-batch and keeps old vectors', () async {
    final directory = await Directory.systemTemp.createTemp('recall-batch-gen');
    addTearDown(() => directory.delete(recursive: true));
    final db = await ChatDb.open(path: '${directory.path}/chat.db');
    addTearDown(db.close);
    await db.recall.load();

    for (var i = 0; i < 10; i++) {
      await db.recall.saveAtom(RecallAtom(
        id: 'atom-$i',
        scope: 'chat',
        kind: RecallKind.preference,
        text: '代际样本 $i',
        version: 1,
        createdAt: 1,
        updatedAt: 1,
      ));
    }
    var generation = 1;
    final indexer = buildIndexer(
      db.recall,
      db.recallVectors,
      embed: (_) async => List<double>.filled(512, 0),
      embedBatch: (texts) async {
        generation = 2;
        return [
          for (final _ in texts) List<double>.filled(512, 0),
        ];
      },
      onChanged: () {},
      enabled: () => true,
      generation: () => generation,
    );

    await indexer.schedule();
    final rows = await db.recallVectors
        .loadValid(modelTag: 'test-model', dimension: 512);
    // The generation flips inside the very first batch, so every save is
    // rejected as stale and nothing is persisted.
    expect(rows, isEmpty);
    await indexer.stopAndDrain();
  });
}

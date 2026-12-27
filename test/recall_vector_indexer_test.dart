import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/db.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/recall/recall_engine.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/recall/recall_settings.dart';
import 'package:paradise/data/recall/recall_vector_indexer.dart';
import 'package:paradise/data/recall/recall_vector_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('background indexing rejects stale text and feeds semantic fusion',
      () async {
    final directory = await Directory.systemTemp.createTemp('recall-vectors');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/chat.db';
    final db = await ChatDb.open(path: path);
    addTearDown(db.close);
    await db.recall.load();

    const chatId = 'chat';
    const original = RecallAtom(
      id: 'atom',
      scope: chatId,
      kind: RecallKind.preference,
      text: '喜欢无糖豆浆',
      version: 1,
      createdAt: 1,
      updatedAt: 1,
    );
    const edited = RecallAtom(
      id: 'atom',
      scope: chatId,
      kind: RecallKind.preference,
      text: '喜欢热豆浆',
      version: 2,
      createdAt: 1,
      updatedAt: 2,
    );
    const pinned = RecallAtom(
      id: 'pinned',
      scope: chatId,
      kind: RecallKind.fact,
      text: '始终注入的资料',
      alwaysOn: true,
      version: 1,
      createdAt: 1,
      updatedAt: 1,
    );
    await db.recall.saveAtom(original);
    await db.recall.saveAtom(pinned);
    var updateDuringEmbedding = true;
    final indexer = RecallVectorIndexer(
      recall: db.recall,
      vectors: db.recallVectors,
      enabled: () => true,
      modelTag: () => 'test-model',
      modelGeneration: () => 1,
      ensureModel: () async {},
      embed: (_) async {
        if (updateDuringEmbedding) {
          updateDuringEmbedding = false;
          await db.recall.saveAtom(edited);
        }
        return List<double>.filled(512, 0)..[0] = 1;
      },
      embedBatch: (texts) async {
        if (updateDuringEmbedding) {
          updateDuringEmbedding = false;
          await db.recall.saveAtom(edited);
        }
        return [
          for (final _ in texts) List<double>.filled(512, 0)..[0] = 1,
        ];
      },
      nowMs: () => 3,
      onChanged: () {},
    );

    await indexer.schedule();
    expect(
        await db.recallVectors
            .loadValid(modelTag: 'test-model', dimension: 512),
        isEmpty);
    await indexer.schedule();
    final rows = await db.recallVectors
        .loadValid(modelTag: 'test-model', dimension: 512);
    expect(rows.single.atomId, original.id);
    expect(rows.single.vector, hasLength(512));
    expect(rows.single.vector.first, 1);
    expect(await db.recallVectors.loadValid(modelTag: 'test-model', dimension: 512, scopes: {'other'}), isEmpty);
    expect(await db.recallVectors.loadValid(modelTag: 'test-model', dimension: 512, scopes: {}), isEmpty);
    final inspectDb = await openDatabase(path);
    addTearDown(inspectDb.close);
    final stored = await inspectDb.rawQuery(
        'SELECT atom_version, content_hash, vec FROM recall_vectors WHERE atom_id = ?',
        [original.id]);
    expect(stored.single['atom_version'], edited.version);
    expect(
        stored.single['content_hash'], RecallVectorStore.contentHash(edited));
    expect((stored.single['vec'] as List<int>).length, 2048);
    expect(
        (await db.recallVectors.coverage(
                atoms: db.recall.allAtoms,
                modelTag: 'test-model',
                dimension: 512))
            .indexed,
        1);
    expect(
        (await db.recallVectors.coverage(
                atoms: db.recall.allAtoms,
                modelTag: 'test-model',
                dimension: 512))
            .eligible,
        1);

    db.recall.readSettings = () => const RecallSettings(
          retrievalMode: RecallRetrievalMode.hybrid,
          minCosine: 0.55,
        );
    final chat = Chat(
      id: chatId,
      persona: Persona(name: 'Ada', prompt: '', color: 0),
    );
    final recalled = RecallEngine(db.recall).snapshot(
      chat,
      'liquid breakfast drink',
      queryVector: List<double>.filled(512, 0)..[0] = 1,
      atomVectors: {rows.single.atomId: rows.single.vector},
    );
    expect(recalled.map((item) => item['id']), contains(original.id));
    await inspectDb.update('recall_atoms', {'text': 'different'}, where: 'id=?', whereArgs: [edited.id]);
    expect(await db.recallVectors.loadValid(modelTag: 'test-model', dimension: 512, scopes: {chatId}), isEmpty);
    await indexer.stopAndDrain();
  });
}

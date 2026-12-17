import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/compaction_types.dart';
import 'package:paradise/data/db.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/recall/recall_scorer.dart';
import 'package:paradise/data/recall/recall_store.dart';
import 'package:paradise/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const checkpoint = Compaction(
  summary: 'Initial history',
  upToMessageId: 'old',
  upToTimestamp: 1,
  reasoningDigest: '',
  createdAt: 3,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late String path;
  setUp(() async {
    SharedPreferences.resetStatic();
    final dir = await Directory.systemTemp.createTemp('recall');
    addTearDown(() => dir.delete(recursive: true));
    path = '${dir.path}/paradise.db';
  });

  test('upgrades v1 and imports only anchored checkpoints exactly once',
      () async {
    final chat =
        Chat(id: 'chat', persona: Persona(name: 'Ada', prompt: '', color: 0));
    final v1 = await openDatabase(path, version: 1, onCreate: (db, _) async {
      await db.execute(
          'CREATE TABLE chats (id TEXT PRIMARY KEY, ord INTEGER NOT NULL, head TEXT NOT NULL)');
      await db.execute(
          'CREATE TABLE messages (chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE, ord REAL NOT NULL, data TEXT NOT NULL, PRIMARY KEY (chat_id, ord))');
    });
    await v1.insert(
        'chats', {'id': chat.id, 'ord': 0, 'head': jsonEncode(chat.toJson())});
    for (final (i, id) in ['old', 'tail'].indexed) {
      await v1.insert('messages', {
        'chat_id': chat.id,
        'ord': i,
        'data':
            jsonEncode(Msg(id: id, out: true, time: i + 1, text: id).toJson())
      });
    }
    await v1.close();
    SharedPreferences.setMockInitialValues({
      'ai.compaction.chat': jsonEncode(checkpoint.toJson()),
      'ai.compaction.orphan': jsonEncode(checkpoint.toJson()),
    });
    final store = await Store.load(dbPath: path);
    expect(store.loadReliable, isTrue);
    expect(store.compactionOf('chat')?.summary, checkpoint.summary);
    expect(store.prefs.getKeys().where((k) => k.startsWith('ai.compaction.')),
        isEmpty);
    expect(store.chats.single.msgs.map((m) => m.id), ['old', 'tail']);
    await store.shutdownForReplace();
    final again = await Store.load(dbPath: path);
    addTearDown(again.shutdownForReplace);
    expect(again.compactionOf('chat')?.upToMessageId, 'old');
  });

  test('checkpoint transaction rolls back when the guard changes during write',
      () async {
    final db = await ChatDb.open(path: path);
    addTearDown(db.close);
    const id = 'chat';
    await db.saveChat(
        Chat(id: id, persona: Persona(name: 'Ada', prompt: '', color: 0)), 0,
        msgs: [Msg(id: 'old', out: true, time: 1, text: 'history')]);
    var checks = 0;
    await expectLater(
        db.recall
            .commitCheckpoint(id, null, checkpoint, valid: () => ++checks < 3),
        throwsA(isA<RecallConflict>()));
    expect(
        await db.recall
            .commitCheckpoint(id, null, checkpoint, valid: () => true),
        isTrue);
    expect(await db.recall.commitCheckpoint(id, null, null, valid: () => true),
        isFalse);
    await db.deleteChat(id);
    expect(db.recall.checkpoint(id), isNull);
  });

  test('lexical evidence, exact word triggers and deterministic ties', () {
    RecallAtom atom(String id, String text,
            [List<String> triggers = const []]) =>
        RecallAtom(
            id: id,
            scope: 'global',
            kind: RecallKind.fact,
            text: text,
            triggers: triggers,
            createdAt: 1,
            updatedAt: 1);
    final atoms = [
      atom('b', 'likes dark coffee'),
      atom('a', 'likes dark coffee'),
      atom('c', 'owns a cat', ['cat']),
      atom('d', 'lives in Hong Kong', ['香港', '岚']),
      atom('e', '喜欢喝茉莉花茶')
    ];
    const scorer = RecallScorer();
    List<String> rank(String q) =>
        scorer.rank(q, atoms).map((a) => a.id).toList();
    expect(rank('the catapult'), isEmpty);
    expect(rank('coffee'), isEmpty);
    expect(rank('dark coffee'), ['a', 'b']);
    expect(rank('cat?'), ['c']);
    expect(rank('岚'), ['d']);
    expect(rank('喝茉莉花茶'), ['e']);
  });
}

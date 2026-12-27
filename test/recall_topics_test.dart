import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/db.dart' show ChatDb;
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<Store> boot([String? path]) async {
    final store = await Store.load(dbPath: path ?? inMemoryDatabasePath);
    addTearDown(store.shutdownForReplace);
    return store;
  }

  RecallAtom card(String id, String scope, String text,
          {String? topicId, int version = 1}) =>
      RecallAtom(
          id: id,
          scope: scope,
          kind: RecallKind.fact,
          text: text,
          topicId: topicId,
          version: version,
          createdAt: 1,
          updatedAt: 1);

  test('RecallTopic json round trip validates and rejects bad input', () {
    final topic = RecallTopic(
        id: 't1',
        scope: 'chat',
        name: '旅行计划',
        summary: '去日本的准备',
        updatedAt: 42);
    expect(RecallTopic.fromJson(topic.toJson()).name, '旅行计划');
    expect(RecallTopic.fromJson({'id': 't', 'scope': 's', 'name': 'n',
        'updatedAt': 1}).version, 1);
    expect(() => RecallTopic.fromJson(
        {'id': '', 'scope': 's', 'name': 'n', 'updatedAt': 1}),
        throwsFormatException);
    expect(() => RecallTopic.fromJson(
        {'id': 't', 'scope': 's', 'name': 'x' * 81, 'updatedAt': 1}),
        throwsFormatException);
    expect(() => RecallTopic.fromJson(
        {'id': 't', 'scope': 's', 'name': 'n', 'summary': 'x' * 241,
        'updatedAt': 1}), throwsFormatException);
    expect(() => RecallTopic.fromJson(
        {'id': 't', 'scope': 's', 'name': 'n', 'updatedAt': 1, 'version': 0}),
        throwsFormatException);
  });

  test('RecallAtom tolerates legacy json without topicId and blank values', () {
    final legacy = {
      'id': 'a',
      'scope': 'chat',
      'kind': 'fact',
      'text': 'old card',
      'triggers': <String>[],
      'locked': false,
      'alwaysOn': false,
      'version': 1,
      'createdAt': 1,
      'updatedAt': 1,
    };
    expect(RecallAtom.fromJson(legacy).topicId, isNull);
    expect(
        RecallAtom.fromJson({...legacy, 'topicId': ''}).topicId, isNull);
    expect(
        RecallAtom.fromJson({...legacy, 'topicId': 't1'}).topicId, 't1');
    expect(
        RecallAtom.fromJson(legacy).toJson().containsKey('topicId'), isFalse);
    expect(RecallAtom.fromJson({...legacy, 'topicId': 't1'}).toJson()['topicId'],
        't1');
    expect(
        RecallAtom.fromJson(legacy).copyWith(topicId: 't9').topicId, 't9');
    expect(RecallAtom.fromJson(
        {...legacy, 'topicId': 't1'}).copyWith(topicId: null).topicId, isNull);
    expect(() => RecallAtom.fromJson({...legacy, 'text': 'x' * 601}),
        throwsFormatException);
    expect(RecallAtom.fromJson({...legacy, 'text': 'x' * 600}).text.length, 600);
    expect(
        () => RecallAtom.fromJson(
            {...legacy, 'triggers': List.generate(17, (i) => 't$i')}),
        throwsFormatException);
    expect(
        RecallAtom.fromJson(
                {...legacy, 'triggers': List.generate(16, (i) => 't$i')})
            .triggers
            .length,
        16);
  });

  test('topics persist, list by scope and survive a restart', () async {
    final dir = await Directory.systemTemp.createTemp('recall-topics');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/paradise.db';
    final store = await boot(path);
    final chat = store.createChat('Ada', 'p');
    final topic = RecallTopic(
        id: 'topic-1',
        scope: chat.id,
        name: 'Cafe plan',
        summary: 'where to meet',
        updatedAt: 7);
    await store.recallStore!.saveTopic(topic);
    expect(store.recallStore!.topics(chat.id).single.id, 'topic-1');
    expect(store.recallStore!.topic('topic-1')?.name, 'Cafe plan');
    await store.recallStore!.saveAtom(
        card('a1', chat.id, 'meets at cafe', topicId: 'topic-1'));
    expect(store.recallStore!.atomsByTopic(chat.id, 'topic-1').single.id, 'a1');
    expect(store.recallStore!.atomsByTopic(chat.id, null), isEmpty);
    await store.shutdownForReplace();
    final reloaded = await Store.load(dbPath: path);
    addTearDown(reloaded.shutdownForReplace);
    expect(reloaded.recallStore!.topics(chat.id).single.id, 'topic-1');
    expect(reloaded.recallStore!.atomsByTopic(chat.id, 'topic-1').single.id,
        'a1');
  });

  test('deleteTopic detaches its atoms without deleting them', () async {
    final store = await boot();
    final chat = store.createChat('Ada', 'p');
    await store.recallStore!.saveTopic(RecallTopic(
        id: 'gone', scope: chat.id, name: 'Old', updatedAt: 1));
    await store.recallStore!
        .saveAtom(card('keep', chat.id, 'still here', topicId: 'gone'));
    await store.recallStore!.saveAtom(card('loose', chat.id, 'no topic'));
    await store.recallStore!.deleteTopic('gone');
    expect(store.recallStore!.topics(chat.id), isEmpty);
    final survivor = store.recallStore!.atom('keep')!;
    expect(survivor.topicId, isNull);
    expect(survivor.text, 'still here');
    expect(store.recallStore!.atoms(chat.id).map((a) => a.id),
        containsAll(['keep', 'loose']));
  });

  test('a topic id from another scope cannot attach to an atom', () async {
    final store = await boot();
    final chat = store.createChat('Ada', 'p');
    await store.recallStore!.saveTopic(
        RecallTopic(id: 't-g', scope: 'other', name: 'G', updatedAt: 1));
    await expectLater(
        store.recallStore!.saveAtom(
            card('a', chat.id, 'wrong topic', topicId: 't-g')),
        throwsA(isA<Exception>()));
  });

  test('scope export carries topics and restore accepts legacy backups', ()
      async {
    final store = await boot();
    final chat = store.createChat('Ada', 'p');
    await store.recallStore!.saveTopic(
        RecallTopic(id: 't1', scope: chat.id, name: 'Plan', updatedAt: 3));
    await store.recallStore!
        .saveAtom(card('a', chat.id, 'with topic', topicId: 't1'));
    final exported = store.recallStore!.exportScope(chat.id);
    expect((exported['topics'] as List).length, 1);
    expect(
        (exported['atoms'] as List).map((a) => (a as Map)['topicId']).toList(),
        ['t1']);
    // Legacy backup: neither topics nor topicId present.
    final legacy = {
      'atoms': [
        {
          'id': 'old',
          'scope': chat.id,
          'kind': 'fact',
          'text': 'legacy card',
          'triggers': <String>[],
          'locked': false,
          'alwaysOn': false,
          'version': 1,
          'createdAt': 1,
          'updatedAt': 1,
        }
      ],
    };
    final scope = store.recallStore!.readScope(chat.id, legacy);
    expect(scope.atoms.single.id, 'old');
    expect(scope.topics, isEmpty);
    expect(scope.atoms.single.topicId, isNull);
    // Restored scope keeps topic membership intact.
    final restored = store.recallStore!.readScope(chat.id,
        jsonDecode(jsonEncode(exported)) as Object);
    expect(restored.topics.single.id, 't1');
    expect(restored.atoms.single.topicId, 't1');
    // An atom pointing at a missing topic is rejected.
    final dangling = {
      ...legacy,
      'atoms': [
        {
          ...(legacy['atoms'] as List).first as Map,
          'topicId': 'missing',
        }
      ],
    };
    expect(() => store.recallStore!.readScope(chat.id, dangling),
        throwsFormatException);
  });

  test('the v3 database upgrades to v4 with topic columns and fts rows', ()
      async {
    final dir = await Directory.systemTemp.createTemp('recall-v3');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/paradise.db';
    // A real v3 library: tables as version 3 created them, one card inside.
    final v3 = await openDatabase(path, version: 3,
        onCreate: (db, _) async {
      await db.execute(
          'CREATE TABLE chats (id TEXT PRIMARY KEY, ord INTEGER NOT NULL, head TEXT NOT NULL)');
      await db.execute(
          'CREATE TABLE messages (chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE, ord INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (chat_id, ord))');
      await db.execute('''CREATE TABLE chat_checkpoints (
        chat_id TEXT PRIMARY KEY REFERENCES chats(id) ON DELETE CASCADE,
        data TEXT NOT NULL
      )''');
      await db.execute('''CREATE TABLE recall_atoms (
        id TEXT PRIMARY KEY, scope TEXT NOT NULL, kind TEXT NOT NULL,
        text TEXT NOT NULL, triggers TEXT NOT NULL, locked INTEGER NOT NULL DEFAULT 0,
        always_on INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
      )''');
      await db.execute(
          'CREATE INDEX recall_atoms_scope ON recall_atoms(scope)');
      await db.execute('''CREATE TABLE recall_profiles (
        scope TEXT PRIMARY KEY, core TEXT NOT NULL DEFAULT '',
        monologue TEXT NOT NULL DEFAULT '', distilled_through TEXT NOT NULL DEFAULT '',
        distilled_at INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 1
      )''');
      await db.execute('''CREATE TABLE recall_vectors (
        atom_id TEXT NOT NULL REFERENCES recall_atoms(id) ON DELETE CASCADE,
        model_tag TEXT NOT NULL, atom_version INTEGER NOT NULL,
        content_hash TEXT NOT NULL, dim INTEGER NOT NULL CHECK (dim > 0),
        vec BLOB NOT NULL, updated_at INTEGER NOT NULL,
        PRIMARY KEY (atom_id, model_tag)
      )''');
    });
    await v3.insert('recall_atoms', {
      'id': 'legacy',
      'scope': 'chat',
      'kind': 'fact',
      'text': 'v3 card 茉莉花茶',
      'triggers': jsonEncode(['香港']),
      'locked': 0,
      'always_on': 0,
      'version': 1,
      'created_at': 1,
      'updated_at': 1,
    });
    await v3.close();

    final db = await ChatDb.open(path: path);
    final sql = await openDatabase(path);
    addTearDown(() async {
      await db.close();
      await sql.close();
    });
    expect(await db.pragma('user_version'), 4);
    final columns =
        await sql.rawQuery('PRAGMA table_info(recall_atoms)');
    expect(columns.any((c) => c['name'] == 'topic_id'), isTrue);
    final tables = await sql.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name IN ('recall_topics', 'recall_atoms_fts')");
    expect(tables.map((t) => t['name']),
        containsAll(['recall_topics', 'recall_atoms_fts']));
    // The v3 card joined the FTS index during migration.
    expect(
        await db.recall.searchFtsCandidateIds(
            scopes: {'chat'}, query: '茉莉花茶'),
        {'legacy'});
    expect(
        await db.recall.searchFtsCandidateIds(
            scopes: {'chat'}, query: '香港'),
        {'legacy'});
  });
}

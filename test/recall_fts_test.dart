import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/db.dart';
import 'package:paradise/data/recall/recall_fts.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/recall/recall_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late ChatDb db;
  late Database sql;
  setUp(() async {
    db = await ChatDb.open(path: inMemoryDatabasePath);
    sql = await openDatabase(inMemoryDatabasePath);
  });
  tearDown(() async {
    await db.close();
    await sql.close();
  });

  RecallAtom atom(String id, String scope, String text,
          {List<String> triggers = const [], String? topicId}) =>
      RecallAtom(
          id: id,
          scope: scope,
          kind: RecallKind.fact,
          text: text,
          triggers: triggers,
          topicId: topicId,
          createdAt: 1,
          updatedAt: 1);

  Future<void> seed(List<RecallAtom> atoms) async {
    for (final a in atoms) {
      await RecallStore.writeAtom(sql, a);
      await RecallFts.upsert(sql, a);
    }
  }

  test('FTS5 is really available and answers token queries', () async {
    final fts = RecallFts(sql);
    expect(await fts.supported(), isTrue);
    final rows = await sql.rawQuery(
        "SELECT sql FROM sqlite_master WHERE name = 'recall_atoms_fts'");
    expect(rows, hasLength(1));
    expect((rows.single['sql'] as String).contains('fts5'), isTrue);
  });

  test('tokenizeForFts emits latin words, cjk bigrams and triggers', () {
    expect(tokenizeForFts('The Dark Coffee'), everyElement(isNot('the')));
    expect(tokenizeForFts('The Dark Coffee'), containsAll(['dark', 'coffee']));
    expect(tokenizeForFts('茉莉花茶'),
        containsAll(['茉莉', '莉花', '花茶', '茶', '花']));
    expect(tokenizeForFts('岚'), ['岚']);
    expect(
        tokenizeForFts('plain', ['香港', 'Cat']), containsAll(['香港', 'cat']));
    expect(tokenizeForFts('', ['  ']), isEmpty);
  });

  test('matchExpression stays safe against fts5 syntax characters', () {
    expect(RecallFts.matchExpression('a OR b'), '"or" OR "b"');
    // A query made only of FTS5 keywords stays literal through quoting.
    expect(RecallFts.matchExpression('near zero'), '"near" OR "zero"');
    expect(RecallFts.matchExpression('茶 (NEAR) "x'), isNotNull);
    expect(RecallFts.matchExpression('   '), isNull);
    expect(RecallFts.matchExpression('the of'), isNull);
  });

  test('searchCandidateIds hits chinese, latin and trigger evidence', () async {
    await seed([
      atom('coffee', 'c1', 'likes dark coffee'),
      atom('tea', 'c1', '喜欢喝茉莉花茶'),
      atom('hk', 'c2', 'lives elsewhere', triggers: ['香港']),
      atom('other', 'c2', 'unrelated'),
    ]);
    final fts = RecallFts(sql);
    expect(
        await fts.searchCandidateIds(sql,
            scopes: {'c1'}, query: 'dark coffee'),
        {'coffee'});
    expect(await fts.searchCandidateIds(sql, scopes: {'c1'}, query: '茉莉花'),
        {'tea'});
    expect(await fts.searchCandidateIds(sql, scopes: {'c1'}, query: '茶'),
        {'tea'});
    expect(await fts.searchCandidateIds(sql, scopes: {'c2'}, query: '香港'),
        {'hk'});
    expect(await fts.searchCandidateIds(sql, scopes: {'c1'}, query: '香港'),
        isEmpty);
    expect(
        await fts.searchCandidateIds(sql,
            scopes: {'c1', 'c2'}, query: 'likes'),
        {'coffee'});
    expect(await fts.searchCandidateIds(sql, scopes: {}, query: 'coffee'),
        isEmpty);
  });

  test('deleteAtom and deleteScope keep the index in step', () async {
    await seed([
      atom('a', 's1', 'alpha card'),
      atom('b', 's1', 'beta card'),
      atom('c', 's2', 'gamma card'),
    ]);
    final fts = RecallFts(sql);
    await RecallFts.deleteAtom(sql, 'a');
    expect(
        await fts.searchCandidateIds(sql, scopes: {'s1'}, query: 'alpha'),
        isEmpty);
    expect(
        await fts.searchCandidateIds(sql, scopes: {'s1'}, query: 'beta'),
        {'b'});
    await RecallFts.deleteScope(sql, 's2');
    expect(
        await fts.searchCandidateIds(sql, scopes: {'s2'}, query: 'gamma'),
        isEmpty);
  });

  test('rebuild backfills the index from committed rows', () async {
    await RecallStore.writeAtom(sql, atom('x', 's', 'restored card 茉莉'));
    await RecallStore.writeAtom(sql,
        atom('y', 's', 'triggered', triggers: ['岚']));
    await RecallFts.rebuild(sql);
    final fts = RecallFts(sql);
    expect(await fts.searchCandidateIds(sql, scopes: {'s'}, query: '茉莉'),
        {'x'});
    expect(await fts.searchCandidateIds(sql, scopes: {'s'}, query: '岚'),
        {'y'});
  });

  test('the store syncs fts through save, delete and distill commits', () async {
    final recall = db.recall;
    final first = RecallAtom(
        id: '1',
        scope: 'chat',
        kind: RecallKind.fact,
        text: 'fresh evidence',
        version: 1,
        createdAt: 1,
        updatedAt: 1);
    await recall.saveAtom(first);
    expect(
        await recall.searchFtsCandidateIds(
            scopes: {'chat'}, query: 'evidence'),
        {'1'});
    final edited = first.copyWith(text: 'rewritten body', version: 2);
    await recall.saveAtom(edited);
    expect(
        await recall.searchFtsCandidateIds(
            scopes: {'chat'}, query: 'evidence'),
        isEmpty);
    expect(
        await recall.searchFtsCandidateIds(
            scopes: {'chat'}, query: 'rewritten'),
        {'1'});
    await recall.deleteAtom(edited);
    expect(
        await recall.searchFtsCandidateIds(
            scopes: {'chat'}, query: 'rewritten'),
        isEmpty);
  });
}

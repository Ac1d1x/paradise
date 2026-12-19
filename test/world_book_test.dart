import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/observable.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/world_book/injector.dart';
import 'package:paradise/data/world_book/world_book.dart';
import 'package:paradise/data/world_book/world_import.dart';
import 'package:paradise/data/world_book/world_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<WorldStore> _loadEmptyStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = await WorldStore.load(await SharedPreferences.getInstance());
  addTearDown(store.dispose);
  return store;
}

class _FailingPrefs extends Fake implements SharedPreferences {
  bool fail = false;
  @override
  Object? get(String key) => null;
  @override
  String? getString(String key) => null;
  @override
  int? getInt(String key) => null;
  @override
  Future<bool> setInt(String key, int value) async => !fail;
  @override
  Future<bool> setString(String key, String value) async => !fail;
  @override
  Future<void> reload() async {}
}

void main() {
  test(
      'failed draft and budget writes preserve committed data and permit retries',
      () async {
    final prefs = _FailingPrefs();
    final store = await WorldStore.load(prefs);
    final entry = WorldEntry(id: 'e', content: 'old');
    final book = await store.create(name: 'Test', entries: [entry]);
    entry.content = 'new';
    prefs.fail = true;
    await expectLater(store.upsertEntry(book.id, entry), throwsStateError);
    await expectLater(store.setBudget(12), throwsStateError);
    expect(store.budgetK, 4);
    expect(store.byId(book.id)!.entries.single.content, 'old');
    expect(store.draft(book.id, 'e')!.content, 'new');
    prefs.fail = false;
    await store.flush();
    entry.content = 'unsaved';
    expect(store.books.single.entries.single.content, 'new');
    for (final id in ['', 'e']) {
      final invalid = book.copy(entries: [entry, entry.copy(id: id)]);
      await expectLater(
          store.importBackupJson({
            'items': [invalid.toJson()]
          }, overwrite: true),
          throwsFormatException);
    }
  });

  test('observable maps notify for a present null key and compare reflexively',
      () {
    var count = 0;
    final map = ObservableMap<String, int?>({'k': null})
      ..onChange = () => count++;
    expect(map == map, isTrue);
    map.remove('k');
    map.remove('k');
    expect(count, 1);
  });
  test('recursive winners displace weaker hits only in their own book', () {
    final books = [
      WorldBook(id: 'one', name: 'Shared', entries: [
        WorldEntry(
            id: 'start',
            keys: ['go'],
            content: 'snow',
            inclusionGroup: 'season',
            groupWeight: 1),
        WorldEntry(
            id: 'late',
            keys: ['snow'],
            content: 'winter',
            inclusionGroup: 'season',
            groupWeight: 2),
        WorldEntry(
            id: 'rejected',
            keys: ['winter'],
            content: 'spring',
            inclusionGroup: 'season',
            groupWeight: 1),
      ]),
      WorldBook(id: 'two', name: 'Shared', entries: [
        WorldEntry(
            id: 'start',
            keys: ['go'],
            content: 'summer',
            inclusionGroup: 'season'),
      ]),
    ];
    final context =
        WorldInjector.evaluate(books, recentMessages: ['go']).context;
    expect(context.beforeChar.map((hit) => hit.entry.content),
        unorderedEquals(['winter', 'summer']));
  });

  test('same-name books have independent headings', () {
    final books = [
      for (final id in ['first', 'second'])
        WorldBook(
            id: id,
            name: 'Shared',
            entries: [WorldEntry(id: 'a', constant: true, content: id)])
    ];
    final context = WorldInjector.evaluate(books, recentMessages: []).context;
    expect(
        '## Shared'.allMatches(context.staticTextFor(EntryPosition.beforeChar)),
        hasLength(2));
  });

  test('pinned text leaves the entire trigger budget available', () {
    final book = WorldBook(id: 'book', name: 'Book', entries: [
      WorldEntry(
          id: 'static', constant: true, content: 'x' * 100, priority: 10),
      WorldEntry(id: 'hit', keys: ['go'], content: 'ok'),
    ]);
    final result =
        WorldInjector.evaluate([book], recentMessages: ['go'], budgetChars: 10);
    expect(result.context.beforeChar, hasLength(2));
    expect(result.dropped, isEmpty);
    expect(result.spent, 10);
  });

  test('dynamic lore keeps slot boundaries ahead of priority ordering', () {
    final book = WorldBook(id: 'book', name: 'Book', entries: [
      WorldEntry(id: 'a', keys: ['go'], content: 'opening'),
      WorldEntry(
          id: 'b',
          keys: ['go'],
          content: 'middle',
          position: EntryPosition.afterChar,
          priority: 3),
      WorldEntry(
          id: 'c',
          keys: ['go'],
          content: 'closing',
          position: EntryPosition.bottomNote,
          priority: 7),
    ]);
    final text = WorldInjector.evaluate([book], recentMessages: ['go'])
        .context
        .dynamicTriggerText();
    expect(text.indexOf('opening'), lessThan(text.indexOf('middle')));
    expect(text.indexOf('middle'), lessThan(text.indexOf('closing')));
  });

  test('recursion scans only newly triggered text and handles invalid regex',
      () {
    final book = WorldBook(id: 'book', name: 'Book', entries: [
      WorldEntry(id: 'a', keys: ['go'], content: 'snow'),
      WorldEntry(id: 'b', keys: ['snow'], content: 'winter ['),
      WorldEntry(
          id: 'c', keys: ['winter'], secondaryKeys: ['snow'], content: 'stale'),
      WorldEntry(id: 'd', keys: ['['], useRegex: true, content: 'literal'),
    ]);
    final ctx = WorldInjector.evaluate([book], recentMessages: ['go']).context;
    expect(ctx.beforeChar.map((hit) => hit.entry.id),
        unorderedEquals(['a', 'b', 'd']));
  });

  test('legacy edit metadata round trips through copy and storage', () {
    final entry = WorldEntry.fromJson({'id': 'legacy', 'aiEditable': true});
    expect(entry.copy().toJson()['aiEditable'], isTrue);
  });

  test('a damaged stored world-book list is marked unreliable', () async {
    SharedPreferences.setMockInitialValues({'world_books': '{broken'});
    final store = await WorldStore.load(await SharedPreferences.getInstance());
    addTearDown(store.dispose);

    expect(store.books, isEmpty);
    expect(store.loadReliable, isFalse);
  });

  test('a damaged book is isolated and ordinary edits cannot overwrite it',
      () async {
    final good = WorldBook(id: 'good', name: 'Good').toJson();
    SharedPreferences.setMockInitialValues({
      'world_books': jsonEncode([
        good,
        {'broken': true}
      ]),
    });
    final prefs = await SharedPreferences.getInstance();
    final store = await WorldStore.load(prefs);
    addTearDown(store.dispose);

    expect(store.books.map((book) => book.id), ['good']);
    expect(store.loadReliable, isFalse);
    await expectLater(store.create(name: 'New'), throwsStateError);
    expect(store.books.map((book) => book.id), ['good']);
    expect(jsonDecode(prefs.getString('world_books')!), [
      good,
      {'broken': true}
    ]);

    await store.importBackupJson({
      'items': [good]
    }, overwrite: true);
    expect(store.loadReliable, isTrue);
    expect(jsonDecode(prefs.getString('world_books')!), [good]);
  });

  test('an invalid overwrite leaves the local world books untouched', () async {
    final store = await _loadEmptyStore();
    final local = await store.create(name: 'Local');

    await expectLater(
      store.importBackupJson(const <String, dynamic>{}, overwrite: true),
      throwsA(isA<FormatException>()),
    );
    expect(store.books.map((book) => book.id), [local.id]);

    await expectLater(
      store.importBackupJson({
        'items': ['broken'],
      }, overwrite: true),
      throwsA(isA<FormatException>()),
    );
    expect(store.books.map((book) => book.id), [local.id]);
  });

  test('whole-word keys treat regex metacharacters as literal', () {
    final book = WorldBook(
      id: 'world',
      name: 'World',
      entries: [
        WorldEntry(
            id: 'term',
            keys: ['a.b'],
            content: 'Matching lore',
            matchWholeWords: true)
      ],
    );
    WorldContext evaluate(String message) =>
        WorldInjector.evaluate([book], recentMessages: [message]).context;

    expect(evaluate('Mention A.B, please.').beforeChar.single.entry.id, 'term');
    expect(evaluate('Mention acb, please.').isEmpty, isTrue);
    expect(evaluate('Mention xa.b, please.').isEmpty, isTrue);
  });

  test('bulk entry IDs are distinct before they are attached to a book',
      () async {
    final store = await _loadEmptyStore();
    final ids = List.generate(4096, (_) => store.newEntryId());
    expect(ids.toSet(), hasLength(ids.length));
  });

  test('put keeps books ordered after a rename', () async {
    final store = await _loadEmptyStore();
    final alpha = await store.create(name: 'Alpha');
    await store.create(name: 'Beta');
    await store.put(alpha.copy()..name = 'Gamma');

    expect(store.books.map((book) => book.name), ['Beta', 'Gamma']);
    expect(store.byId(alpha.id)?.name, 'Gamma');
  });

  test('Tavern position 3 imports as a bottom note without extensions', () {
    final raw = jsonEncode({
      'entries': {
        '0': {'content': 'Closing note', 'position': 3, 'constant': true},
      },
    });
    final book = WorldIo.parse(raw).single;
    expect(book.entries.single.position, EntryPosition.bottomNote);
    final context =
        WorldInjector.evaluate([book], recentMessages: const []).context;
    expect(context.bottomNote.single.entry.content, 'Closing note');
  });

  test('ordinary green trigger lore falls back when recall did not select it',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    final book = await store.worldBooks.create(
      name: 'World',
      entries: [
        WorldEntry(
          id: 'always',
          content: 'The sky is green.',
          constant: true,
        ),
        WorldEntry(
          id: 'dragon',
          content: 'Dragons sleep under the north road.',
          keys: const ['dragon'],
        ),
      ],
    );
    final chat = store.createChat('A', 'p', worldBookIds: [book.id]);
    chat.msgs.add(Msg(
      id: 'u1',
      out: true,
      text: 'A dragon crosses the road.',
      time: 1,
    ));

    final firstSystem = store.worldSystemPromptFor(chat);
    expect(firstSystem, contains('The sky is green.'));
    expect(firstSystem, isNot(contains('Dragons sleep under the north road.')));
    final firstTurns = await store.worldPreparedHistoryFor(chat);
    final firstTail = firstTurns.last.content
        .whereType<TextPart>()
        .map((part) => part.text)
        .join('\n');
    expect(firstTail, contains('[WORLD LORE — triggered this turn]'));
    expect(firstTail, contains('Dragons sleep under the north road.'));
    chat.msgs.last.data['recallSnapshot'] = [
      {
        'id': 'world:[1m${book.id}[0m:dragon',
        'scope': chat.id,
        'text': 'Frozen lore',
        'bookId': book.id,
        'entryId': 'dragon',
      }
    ];
    for (final policy in [
      store.recallSettings.copyWith(absorbWorldLore: false),
      store.recallSettings.copyWith(enabled: false),
    ]) {
      store.setRecallSettings(policy);
      final turns = await store.worldPreparedHistoryFor(chat);
      final parts = turns.last.content.whereType<TextPart>();
      expect(parts.any((part) => part.text.contains('Frozen lore')), isFalse);
      expect(parts.last.text, contains('Dragons sleep under the north road.'));
      expect(parts.last.ephemeral, isTrue);
      expect(store.worldSystemPromptFor(chat), firstSystem);
    }
    store.setRecallSettings(store.recallSettings.copyWith(enabled: true));

    chat.persona.memoryAccess = MemoryAccess.off;
    final offTurns = await store.worldPreparedHistoryFor(chat);
    final offTail = offTurns.last.content.whereType<TextPart>().toList();
    expect(
        offTail.any((part) =>
            part.text.contains('Dragons sleep under the north road.')),
        isTrue);
    expect(offTail.last.ephemeral, isTrue);
    chat.persona.memoryAccess = MemoryAccess.full;

    chat.msgs.add(Msg(id: 'a1', out: false, text: 'It passes.', time: 2));
    chat.msgs.add(Msg(
      id: 'u2',
      out: true,
      text: 'The dragon is still there.',
      time: 3,
    ));
    final secondSystem = store.worldSystemPromptFor(chat);
    expect(secondSystem, firstSystem,
        reason: 'a dynamic hit must not rewrite one byte of the system prefix');
    final secondTurns = await store.worldPreparedHistoryFor(chat);
    final secondTail = secondTurns.last.content
        .whereType<TextPart>()
        .map((part) => part.text)
        .join('\n');
    expect(secondTail, contains('[WORLD LORE — triggered this turn]'));
  });

  test('probability rolls follow the message turn without the human engine',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    final book = await store.worldBooks.create(
      name: 'Dice',
      entries: [
        WorldEntry(
          id: 'coin',
          content: 'The coin lands heads.',
          keys: const ['roll'],
          probability: 0.5,
        ),
      ],
    );
    final chat = store.createChat('A', 'p', worldBookIds: [book.id]);
    final seen = <bool>{};
    for (var i = 0; i < 24; i++) {
      chat.msgs.add(Msg(
        id: 'u$i',
        out: true,
        text: 'roll',
        time: i,
      ));
      seen.add(store.worldContextFor(chat).beforeChar.isNotEmpty);
    }
    expect(seen, hasLength(2),
        reason: 'the seed must move as the conversation advances');
  });

  test('an explicit atDepth entry stays out of the dynamic tail', () {
    final book = WorldBook(
      id: 'depth',
      name: 'Depth',
      entries: [
        WorldEntry(
          id: 'deep',
          content: 'A depth-only fact.',
          keys: const ['deep'],
          position: EntryPosition.atDepth,
        ),
      ],
    );
    final context =
        WorldInjector.evaluate([book], recentMessages: const ['deep']).context;
    expect(context.atDepth, hasLength(1));
    expect(context.dynamicTriggerText(), isEmpty);
  });
}

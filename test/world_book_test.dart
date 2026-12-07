import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/world_book/injector.dart';
import 'package:paradise/data/world_book/migrate.dart';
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

void main() {
  test('whole-word keys treat regex metacharacters as literal', () {
    final book = WorldBook(
      id: 'world',
      name: 'World',
      entries: [
        WorldEntry(id: 'term', keys: ['a.b'], content: 'Matching lore', matchWholeWords: true)
      ],
    );
    WorldContext evaluate(String message) => WorldInjector.evaluate([book], recentMessages: [message]).context;

    expect(evaluate('Mention A.B, please.').beforeChar.single.entry.id, 'term');
    expect(evaluate('Mention acb, please.').isEmpty, isTrue);
    expect(evaluate('Mention xa.b, please.').isEmpty, isTrue);
  });

  test('migration skips blank taboos but retains real prohibitions', () {
    var nextId = 0;
    String newEntryId() => 'entry-${nextId++}';

    final entries = LegacyCardSheet.entries({'values': 'Be kind.', 'taboos': ' \t'}, newEntryId: newEntryId);
    expect(entries.single.content, 'Be kind.');
    expect(nextId, 1);
    final prohibitions = LegacyCardSheet.entries({'taboos': 'Lie'}, newEntryId: newEntryId);
    expect(prohibitions.single.content, 'Never do or say: Lie');
  });

  test('bulk entry IDs are distinct before they are attached to a book', () async {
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
    final context = WorldInjector.evaluate([book], recentMessages: const []).context;
    expect(context.bottomNote.single.entry.content, 'Closing note');
  });
}

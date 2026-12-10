import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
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

  test('constant lore stays in system while triggered lore moves to the user tail',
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

  test('the editable world prompt names the memory update action', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    final book = await store.worldBooks.create(
      name: 'Editable',
      entries: [
        WorldEntry(
          id: 'sheet',
          content: 'Old sheet.',
          constant: true,
          aiEditable: true,
        ),
      ],
    );
    final chat = store.createChat('A', 'p', worldBookIds: [book.id]);
    final block = store.worldEditableBlock(chat);
    expect(block, contains('memory with action "update_world"'));
    expect(block, isNot(contains('update_world_entry')));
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

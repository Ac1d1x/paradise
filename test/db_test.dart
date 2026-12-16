import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/db.dart';
import 'package:paradise/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The database has to hold a chat history that SharedPreferences could not: a
/// few hundred thousand messages, written one at a time, read in order.
void main() {
  setUpAll(() {
    // the ffi factory rather than the global openDatabase, so production code
    // stays free of a test only parameter
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late ChatDb db;

  setUp(() async {
    // in memory, so each test starts empty and nothing touches the device
    db = await ChatDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() => db.close());

  Chat chat(String id, {int unread = 0, String draft = ''}) => Chat(
        id: id,
        persona: Persona(name: 'p$id', prompt: 'x', color: 0),
        unread: unread,
        draft: draft,
      );

  Msg msg(String text) => Msg(id: text, out: false, text: text, time: 1);

  group('schema', () {
    test('a chat with no messages round trips its metadata', () async {
      await db.saveChat(chat('a', unread: 3, draft: 'hi'), 0);

      final loaded = await db.loadChats();
      expect(loaded.length, 1);
      expect(loaded.first.id, 'a');
      expect(loaded.first.unread, 3);
      expect(loaded.first.draft, 'hi');
      expect(loaded.first.msgs, isEmpty);
      expect(await db.count('a'), 0);
    });

    test('messages round trip in order', () async {
      await db.saveChat(chat('a'), 0, msgs: [for (var i = 0; i < 5; i++) msg('m$i')]);
      final page = await db.loadMsgs('a');
      expect(page.map((m) => m.text), ['m0', 'm1', 'm2', 'm3', 'm4']);
      expect(await db.count('a'), 5);
    });

    test('deleting a chat takes its messages with it', () async {
      // ON DELETE CASCADE, so any path that removes a chat cannot leak rows
      await db.saveChat(chat('a'), 0);
      await db.saveChat(chat('a'), 0, msgs: [msg('x')]);
      await db.deleteChat('a');

      expect(await db.loadChats(), isEmpty);
      expect(await db.count('a'), 0);
    });
  });

}

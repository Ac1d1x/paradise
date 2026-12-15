import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Store persistence on SQLite: incremental row writes, ordering across
/// restarts, deletions, and graceful fallback when SQLite cannot be opened.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final tempDirs = <Directory>[];

  Future<void> flush() =>
      Future<void>.delayed(const Duration(milliseconds: 500));

  Directory device = Directory.systemTemp;
  Future<Store> boot(Map<String, Object> prefs, {String? path}) async {
    await flush();
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues(prefs);
    return Store.load(dbPath: path ?? p.join(device.path, 'paradise.db'));
  }

  Future<Store> restart() async {
    final sp = await SharedPreferences.getInstance();
    final carried = {for (final k in sp.getKeys()) k: sp.get(k)!};
    return boot(carried);
  }

  setUp(() async {
    device = await Directory.systemTemp.createTemp('store_db_test');
    tempDirs.add(device);
  });

  tearDownAll(() async {
    for (final dir in tempDirs) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  test('edits and incremental appends reach SQLite one chat at a time',
      () async {
    final s = await boot({});
    final c1 = s.createChat('Her', 'x');
    final c2 = s.createChat('Him', 'y');
    for (var i = 0; i < 6; i++) {
      s.addOut(c1, text: 'm$i');
    }
    await s.flush();

    // Appending a message to c1 (incremental path: 1 dirty row vs 7 total)
    // and to c2 must both persist cleanly.
    s.addOut(c1, text: 'm6');
    s.addOut(c2, text: 'new');
    await s.flush();

    final again = await boot({});
    expect(again.chats.map((c) => c.id), [c1.id, c2.id]);
    expect(again.chats.first.msgs.map((m) => m.text),
        ['m0', 'm1', 'm2', 'm3', 'm4', 'm5', 'm6']);
    expect(again.chats.last.msgs.map((m) => m.text), ['new']);
  });

  test('deleting a chat takes its rows with it', () async {
    final s = await boot({});
    final c1 = s.createChat('Her', 'x');
    final c2 = s.createChat('Him', 'y');
    s.addOut(c1, text: 'bye');
    await s.flush();

    s.deleteChat(c1);
    await s.flush();

    final again = await boot({});
    expect(again.chats.map((c) => c.id), [c2.id]);
  });

  test('a true first launch starts empty and stays stable across restarts',
      () async {
    final s = await boot({});
    expect(s.chats, isEmpty);
    s.createChat('Later', 'p');
    await s.flush();

    final again = await restart();
    expect(again.chats.single.persona.name, 'Later');
  });

  test('a new chat greeting survives a SQLite restart without further edits',
      () async {
    final store = await boot({});
    final chat = store.createChat('Her', 'p', greeting: '  Welcome  ');
    await store.flush();

    final reloaded = await boot({});
    final restored = reloaded.chats.single;
    expect(restored.id, chat.id);
    expect(restored.msgs, hasLength(1));
    final greeting = restored.msgs.single;
    expect(greeting.id, chat.msgs.single.id);
    expect(greeting.text, 'Welcome');
    expect(greeting.out, isFalse);
  });

  test('a new chat lands after existing ones across restarts', () async {
    final s = await boot({});
    final c1 = s.createChat('First', 'x');
    final c2 = s.createChat('Second', 'y');
    await s.flush();

    final reloaded = await boot({});
    final c3 = reloaded.createChat('Third', 'z');
    await reloaded.flush();

    final again = await boot({});
    expect(again.chats.map((e) => e.id), [c1.id, c2.id, c3.id]);
  });

  test('without a database the prefs fallback path still works', () async {
    final blocker = Directory(p.join(device.path, 'blocker'));
    await blocker.create();
    final blob = <String, Object>{
      'chats': jsonEncode([
        {
          'id': 'c1',
          'persona': {'name': 'Her', 'prompt': 'x', 'color': 0},
          'msgs': <dynamic>[],
        },
        {
          'id': 'c2',
          'persona': {'name': 'Him', 'prompt': 'y', 'color': 1},
          'msgs': <dynamic>[],
        },
      ]),
    };
    final fallback = await boot(blob, path: blocker.path);
    expect(fallback.chats.map((c) => c.id), ['c1', 'c2']);
    fallback.deleteChat(fallback.chats.first);
    await flush();
    expect(fallback.chats.map((c) => c.id), ['c2']);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/store_lease.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/human/engine/proactive_queue.dart';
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
  final opened = <Store>[];

  Future<void> closeOpened() async {
    for (final s in opened.reversed) {
      try {
        await s.shutdownForReplace();
      } catch (_) {}
    }
    opened.clear();
  }

  Directory device = Directory.systemTemp;
  Future<Store> boot(Map<String, Object> prefs, {String? path}) async {
    await closeOpened();
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues(prefs);
    final store =
        await Store.load(dbPath: path ?? p.join(device.path, 'paradise.db'));
    opened.add(store);
    return store;
  }

  Future<Store> restart() async {
    await closeOpened();
    final sp = await SharedPreferences.getInstance();
    final carried = {for (final k in sp.getKeys()) k: sp.get(k)!};
    return boot(carried);
  }

  setUp(() async {
    device = await Directory.systemTemp.createTemp('store_db_test');
    tempDirs.add(device);
  });

  tearDown(closeOpened);

  tearDownAll(() async {
    for (final dir in tempDirs) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  test('paused writer excludes work and the next owner reloads both stores',
      () async {
    SharedPreferences.setMockInitialValues({});
    final path = p.join(device.path, 'writer.db');
    final db = p.join(device.path, 'paradise.db');
    final owner = (await StoreLease.acquire(background: false, path: path))!;
    final live = await Store.load(dbPath: db);
    live.releaseWriter = owner.release;
    live.createChat('A', '');
    live.setForeground(false);
    expect(await StoreLease.acquire(background: true, path: path), isNull);
    await live.shutdownForReplace();
    final worker = (await StoreLease.acquire(background: true, path: path))!;
    final background = await Store.load(dbPath: db);
    background.humanSay(background.chats.single, 'from worker',
        proactive: true);
    await background.saveRecallProfile(
        const RecallProfile('global', core: 'saved'));
    await background.shutdownForReplace();
    await worker.release();
    final next = (await StoreLease.acquire(background: false, path: path))!;
    final resumed = await Store.load(dbPath: db);
    expect(resumed.chats.single.msgs.single.text, 'from worker');
    expect(resumed.recallStore!.profile('global').core, 'saved');
    await resumed.shutdownForReplace();
    await next.release();
  });

  test('delete cascades and clear resets interaction across restart', () async {
    final store = await boot({});
    final ai = await AiConfig.load();
    store.attachAi(ai);
    final chat = store.createChat('deleted', '');
    final kept = store.createChat('kept', '');
    final hub = store.human!;
    await store.saveRecallProfile(RecallProfile(chat.id, core: 'forgotten'));
    await store.saveRecallProfile(RecallProfile(kept.id, core: 'retained'));
    hub.interruptNotes[chat.id] = 'draft';
    hub.scheduler.tasks.add(ScheduledTask(
        id: 'reminder',
        chatId: chat.id,
        fireAt: 1,
        prompt: 'wake',
        createdAt: 1));
    final cancelled = <String>[];
    hub.onCancelNotify = cancelled.add;
    kept.human
      ..noteUser(100)
      ..noteAi(101)
      ..nextCheckinAt = 200;
    await store.flush();
    store.clearHistory(kept);
    store.deleteChat(chat);
    await store.flush();
    expect(cancelled, contains('task_reminder'));
    expect(hub.interruptNotes, isEmpty);
    expect(store.compactionOf(chat.id), isNull);
    final reloaded = await restart();
    expect(reloaded.chats.single.id, kept.id);
    expect(reloaded.chats.single.human.lastUserAt, 0);
    expect(reloaded.chats.single.human.lastAiAt, 0);
    expect(reloaded.chats.single.human.nextCheckinAt, 0);
    expect(reloaded.recallStore!.profile(chat.id).core, isEmpty);
    expect(reloaded.recallStore!.profile(kept.id).core, 'retained');
    expect(reloaded.human!.scheduler.tasks, isEmpty);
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

  test('legacy chats migrate once and stay deleted after restart', () async {
    final s = await boot({
      'chats': jsonEncode([
        {
          'id': 'legacy',
          'persona': {'name': 'Legacy', 'prompt': 'x', 'color': 0},
          'msgs': [
            {'id': 'm', 'out': true, 'text': 'old', 'time': 1}
          ]
        }
      ])
    });
    expect(s.chats.single.msgs.single.text, 'old');
    final fresh = await restart();
    fresh.deleteChat(fresh.chats.single);
    await fresh.flush();
    expect((await restart()).chats, isEmpty);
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
    await fallback.flush();
    expect(fallback.chats.map((c) => c.id), ['c2']);
  });
}

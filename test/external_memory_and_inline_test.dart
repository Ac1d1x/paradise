import 'dart:io';
import 'package:paradise/data/conversation/reply_run.dart';
import 'package:paradise/data/human/engine/proactive_engine.dart';
import 'package:paradise/data/human/engine/proactive_queue.dart';
import 'package:paradise/data/human/hub.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/tools/companion_schedule_tools.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('external_memory_test');
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('legacy prose is ignored even when malformed', () async {
    SharedPreferences.setMockInitialValues({'h_memory': '{broken'});
    final store = await Store.load(dbPath: p.join(dir.path, 'legacy.db'));
    expect(store.loadReliable, isTrue);
    expect(store.recallStore!.profile('global').core, isEmpty);
    expect(store.prefs.getString('h_memory'), '{broken');
    await store.shutdownForReplace();
  });

  test('steering invalidates a sleeping generation after draining the queue',
      () async {
    final store = await Store.load(dbPath: p.join(dir.path, 'paradise.db'));
    final chat = store.createChat('A', 'p');
    final run = ConversationRun();
    final presentation = store.humanMode.createSink(chat, run, proactive: true);
    presentation.env.nextAt = store.nowMs + 5000;
    await presentation.sink.onText('old\n\n');
    await Future<void>.delayed(Duration.zero);
    expect(run.pacingWaiters, isNotEmpty);
    run.steer('new');
    run.steeringQueue.clear();
    await presentation.sink.onSteering('new');
    await presentation.sink.finish();
    expect(chat.msgs, isEmpty);
    await store.shutdownForReplace();
  });

  test('closed fenced code retains punctuation', () async {
    final store = await Store.load(dbPath: p.join(dir.path, 'paradise.db'));
    store.human!.settings.punct = 1;
    final chat = store.createChat('A', 'p');
    final presentation =
        store.humanMode.createSink(chat, ConversationRun(), proactive: true);
    presentation.env.nextAt = 0;
    await presentation.sink.onText('```txt\nx。y\n```\n');
    await presentation.sink.finish();
    expect(chat.msgs.single.text, contains('x。y'));
    await store.shutdownForReplace();
  });

  test('manual reminders respect gates and persist a non-replayable claim',
      () async {
    final store = await Store.load(dbPath: p.join(dir.path, 'paradise.db'));
    final chat = store.createChat('A', 'p');
    final hub = store.human!;
    final task = hub.scheduler
        .schedule(chatId: chat.id, delayMs: 0, prompt: 'x', urgent: true);
    hub.changed(tasks: true);
    await hub.flush();
    var calls = 0;
    final engine = ProactiveEngine(
        hub: () => hub,
        chats: () => store.chats,
        activeRuns: {},
        nowMs: () => store.nowMs,
        reply: (c, t) async {
          calls++;
          final restarted = await HumanHub.load(store.prefs);
          expect(restarted.scheduler.byId(t.id)!.open, isFalse);
          return true;
        });
    hub.settings.proactive = false;
    await engine.triggerTaskNow(task.id);
    expect(calls, 0);
    hub.settings.proactive = true;
    await Future.wait(
        [engine.triggerTaskNow(task.id), engine.triggerTaskNow(task.id)]);
    expect(calls, 1);
    expect(task.status, TaskStatus.done);
    await store.shutdownForReplace();
  });

  group('parseRemindAt and remind tool', () {
    test('parses local datetime and clock-only rollover', () {
      final now = DateTime(2026, 12, 15, 20, 0).millisecondsSinceEpoch;
      expect(
        parseRemindAt('2026-12-16 08:30', now),
        DateTime(2026, 12, 16, 8, 30).millisecondsSinceEpoch,
      );
      expect(
        parseRemindAt('21:15', now),
        DateTime(2026, 12, 15, 21, 15).millisecondsSinceEpoch,
      );
      expect(
        parseRemindAt('08:30', now),
        DateTime(2026, 12, 16, 8, 30).millisecondsSinceEpoch,
      );
      expect(parseRemindAt('not-a-time', now), isNull);
    });

    test('sets and cancels reminder tasks cleanly', () async {
      final store = await Store.load(dbPath: p.join(dir.path, 'paradise.db'));
      final hub = store.human!..settings.proactive = true;
      final chat = store.createChat('小满', 'be kind');
      final now = DateTime(2026, 12, 15, 20, 0).millisecondsSinceEpoch;
      final tool =
          companionRemindTools(chat: chat, hub: hub, nowMs: () => now).single;

      final foreign = hub.scheduler
          .schedule(chatId: 'other', delayMs: 60000, prompt: 'test');
      await tool.run({'action': 'cancel', 'id': foreign.id});
      expect(foreign.open, isTrue);
      hub.scheduler.tasks.remove(foreign);
      final setOut = await tool.run({
        'action': 'set',
        'in_minutes': 30,
        'note': '喝水休息一下',
      });
      expect(setOut, contains('Reminder '));
      expect(hub.scheduler.open(chatId: chat.id), hasLength(1));
      final id = hub.scheduler.open(chatId: chat.id).single.id;

      final cancelOut = await tool.run({'action': 'cancel', 'id': id});
      expect(cancelOut, contains('Cancelled $id'));
      expect(hub.scheduler.open(chatId: chat.id), isEmpty);
    });
  });
}

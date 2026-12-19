import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup/backup_module.dart';
import 'package:paradise/data/db.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_paths.dart';

/// Auto backup: the schedule decides when, the sink decides where, the store
/// tick writes what. Each layer gets its own test so a regression points at
/// the layer that broke.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('AutoBackup.shouldRun', () {
    test(
        'change mode runs only on real changes, with a gap after the last write',
        () {
      final ab = AutoBackup()..mode = 'change';
      final now = DateTime(2026, 10, 6, 12, 0);
      expect(ab.shouldRun(now, dataChanged: true), isTrue,
          reason: 'first backup');
      ab.noteSuccess(now, 42);
      expect(ab.shouldRun(now, dataChanged: true), isFalse,
          reason: 'too soon after the last write');
      expect(
          ab.shouldRun(now.add(const Duration(minutes: 1)), dataChanged: false),
          isFalse,
          reason: 'nothing changed');
      expect(
          ab.shouldRun(now.add(const Duration(minutes: 1)), dataChanged: true),
          isTrue);
    });

    test('interval mode runs when the interval elapsed regardless of changes',
        () {
      final ab = AutoBackup()
        ..mode = 'interval'
        ..intervalMin = 60;
      final now = DateTime(2026, 10, 6, 12, 0);
      ab.noteSuccess(now, 1);
      expect(
          ab.shouldRun(now.add(const Duration(minutes: 30)),
              dataChanged: false),
          isFalse);
      expect(
          ab.shouldRun(now.add(const Duration(minutes: 61)),
              dataChanged: false),
          isTrue);
    });

    test('window mode runs once per day inside the window only', () {
      final ab = AutoBackup()
        ..mode = 'window'
        ..windowStart = 180 // 03:00
        ..windowEnd = 300; // 05:00
      final inWindow = DateTime(2026, 10, 6, 4, 0);
      final outWindow = DateTime(2026, 10, 6, 12, 0);
      expect(ab.shouldRun(outWindow, dataChanged: false), isFalse,
          reason: 'outside the window');
      expect(ab.shouldRun(inWindow, dataChanged: false), isTrue,
          reason: 'inside, not yet written today');
      ab.noteSuccess(inWindow, 1);
      expect(
          ab.shouldRun(inWindow.add(const Duration(hours: 1)),
              dataChanged: false),
          isFalse,
          reason: 'already written in this window');
      expect(
          ab.shouldRun(DateTime(2026, 10, 7, 4, 0), dataChanged: false), isTrue,
          reason: 'the next day is a new window');
    });

    test('off never runs', () {
      final ab = AutoBackup()..mode = 'off';
      expect(ab.shouldRun(DateTime(2026, 10, 6), dataChanged: true), isFalse);
    });
  });

  group('DirBackupSink', () {
    test('repeated writes replace the one fixed-name archive', () async {
      final dir = await Directory.systemTemp.createTemp('autobackup_sink');
      try {
        final sink = DirBackupSink(dir);
        expect(await sink.read(), isNull);
        expect(await sink.exists(), isFalse);
        final backup = File(p.join(dir.path, autoBackupName));
        await sink.write([1, 2, 3]);
        expect(await backup.readAsBytes(), [1, 2, 3]);
        await sink.write([9, 8, 7]);
        expect(await sink.read(), [9, 8, 7]);
        expect(dir.listSync().whereType<File>().map((f) => p.basename(f.path)),
            [autoBackupName]);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('failed replacement leaves staging cleaned up', () async {
      final dir = await Directory.systemTemp.createTemp('autobackup_failure');
      try {
        final sink = DirBackupSink(dir);
        // A destination directory makes the final rename fail after staging.
        await Directory(p.join(dir.path, autoBackupName)).create();
        await expectLater(sink.write([8]), throwsA(isA<FileSystemException>()));
        expect(
            dir
                .listSync()
                .whereType<Directory>()
                .map((d) => p.basename(d.path)),
            [autoBackupName]);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  test('MediaStore receives file paths and consumes its cache reads', () async {
    final dir = await Directory.systemTemp.createTemp('autobackup_media');
    SharedPreferences.setMockInitialValues({});
    final originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = FakePathProvider(dir.path);
    const channel = MethodChannel('paradise/backup');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      PathProviderPlatform.instance = originalPaths;
      await dir.delete(recursive: true);
    });
    final nativeRead = File(p.join(dir.path, 'native-read.zip'));
    await nativeRead.writeAsBytes([1, 2, 3]);
    String? sentPath;
    var sentSize = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'write':
          sentPath = (call.arguments as Map)['path'] as String;
          sentSize = await File(sentPath!).length();
          return null;
        case 'read':
          return nativeRead.path;
        case 'exists':
          return true;
        default:
          throw MissingPluginException();
      }
    });
    final sink = MediaStoreBackupSink();
    await sink.write(Uint8List(2 * 1024 * 1024));
    expect(sentSize, 2 * 1024 * 1024);
    expect(await File(sentPath!).exists(), isFalse);
    expect(await sink.exists(), isTrue);
    expect(await sink.read(), [1, 2, 3]);
    expect(await nativeRead.exists(), isFalse);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'write') throw PlatformException(code:'failed');
      return nativeRead.path;
    });
    await nativeRead.writeAsBytes([1]);
    await sink.write([2,3]);
    expect(await MediaStoreBackupSink().read(),[2,3]);
    expect(await nativeRead.exists(),isTrue);
  });

  group('store tick', () {
    late Directory device;

    setUp(() async {
      device = await Directory.systemTemp.createTemp('autobackup_store');
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues({
        'chats': '[]',
        'onboarded': true,
        'autoBackup.fullAt': DateTime.now().millisecondsSinceEpoch,
      });
    });

    test('pending backup revision survives a writer handoff', () async {
      final path = p.join(device.path, 'handoff.db');
      final sink = _RecordingSink();
      final first = await Store.load(dbPath: path);
      first.debugBackupSink = sink;
      await first.backupNow();
      await first.shutdownForReplace();
      final second = await Store.load(dbPath: path);
      second.debugBackupSink = sink;
      final later = DateTime.now().add(const Duration(minutes: 5));
      await second.debugAutoBackupTick(later);
      expect(sink.writes, 1);
      second.createChat('new', 'prompt');
      await second.shutdownForReplace();
      final third = await Store.load(dbPath: path);
      third.debugBackupSink = sink;
      await third.debugAutoBackupTick(later);
      expect(sink.writes, 2);
      await third.shutdownForReplace();
      await device.delete(recursive: true);
    });

    Future<Store> boot() async {
      final store =
          await Store.load(dbPath: p.join(device.path, 'paradise.db'));
      addTearDown(() async {
        await store.shutdownForReplace();
        await device.delete(recursive: true);
      });
      return store;
    }

    File onlyZip(Directory dir) => dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.$autoBackupExt'))
        .single;

    test('setAutoBackup writes a real backup archive through the sink',
        () async {
      final s = await boot();
      final dir = Directory(p.join(device.path, 'out'));
      s.debugBackupSink = DirBackupSink(dir);
      s.chats.add(
          Chat(id: 'c1', persona: Persona(name: 'Her', prompt: 'x', color: 0)));
      s.chatsChanged();

      await s.setAutoBackup(mode: 'change');

      final f = onlyZip(dir);
      expect(await f.exists(), isTrue,
          reason: 'enabling the schedule must produce a backup at once');
      final bytes = await f.readAsBytes();
      expect(looksLikeZip(bytes), isTrue);
      expect(await s.readAutoBackup(), bytes);
      expect(s.autoBackup.lastAt, greaterThan(0));
    });

    test('backupNow writes a fresh archive even when the schedule just ran',
        () async {
      final s = await boot();
      final dir = Directory(p.join(device.path, 'out'));
      s.debugBackupSink = DirBackupSink(dir);

      await s.setAutoBackup(mode: 'interval', intervalMin: 720);
      final first = onlyZip(dir);
      expect(p.basename(first.path), autoBackupName);
      final t1 = await first.lastModified();

      await Future<void>.delayed(const Duration(milliseconds: 20));
      await s.backupNow();
      final newest = onlyZip(dir);
      expect(newest.path, first.path,
          reason: 'backupNow replaces the same name');
      expect((await newest.lastModified()).isBefore(t1), isFalse);
    });

    test('15-second ticks skip serialization before the policy is due',
        () async {
      final store = await boot();
      final chat = store.createChat('Her', 'x');
      final sink = _RecordingSink();
      store.debugBackupSink = sink;
      final now = DateTime.now();
      store.autoBackup.lastAt = now.millisecondsSinceEpoch;
      for (final seconds in [15, 30]) {
        await store.debugAutoBackupTick(now.add(Duration(seconds: seconds)));
        expect(sink.writes, 0);
      }
      await store.debugAutoBackupTick(now.add(const Duration(seconds: 45)));
      expect(parseJsonBackupArchive(sink.bytes!).document.chats.single['id'], chat.id);
      expect(sink.writes, 1);
      await store.debugAutoBackupTick(now.add(const Duration(seconds: 90)));
      expect(sink.writes, 1, reason: 'backup bookkeeping does not dirty the Store');
    });

    test(
        'automatic writes wait until onboarding has offered the previous backup',
        () async {
      final store = await boot();
      final sink = _RecordingSink();
      store.debugBackupSink = sink;
      store.setOnboarded(false);
      final now = DateTime.now();
      await store.debugAutoBackupTick(now);
      expect(sink.writes, 0);
      store.setOnboarded(true);
      await store.debugAutoBackupTick(now.add(const Duration(seconds: 15)));
      expect(sink.writes, 1);
    });

    test('a settings update during a write remains dirty for the next tick',
        () async {
      final store = await boot();
      final entered = Completer<void>();
      final finish = Completer<void>();
      final sink = _RecordingSink(
        onWrite: (count) async {
          if (count != 1) return;
          entered.complete();
          await finish.future;
        },
      );
      store.debugBackupSink = sink;
      final now = DateTime.now();
      final pending = store.debugAutoBackupTick(now);
      await entered.future;
      store.setHaptics(false);
      finish.complete();
      await pending;
      expect(parseJsonBackupArchive(sink.bytes!).document.settings['haptics'],
          isTrue);
      await store.debugAutoBackupTick(now.add(const Duration(seconds: 45)));
      expect(sink.writes, 2);
      expect(parseJsonBackupArchive(sink.bytes!).document.settings['haptics'],
          isFalse);
    });

    test('a failed write does not reset last success and remains eligible',
        () async {
      final store = await boot();
      final sink = _RecordingSink(onWrite: (count) async {
        if (count == 1)
          throw const FileSystemException('simulated write failure');
      });
      store.debugBackupSink = sink;
      final now = DateTime.now();
      final lastSuccess =
          now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch;
      store.autoBackup.lastAt = lastSuccess;
      await store.backupNow();
      expect(store.autoBackup.lastAt, lastSuccess);
      await store.debugAutoBackupTick(now);
      expect(sink.writes, 2);
      expect(store.autoBackup.lastAt, now.millisecondsSinceEpoch);
    });

    /// A database with one readable chat and one head that cannot parse.
    Future<void> dbWithBadHead(String path) async {
      final seed = await ChatDb.open(path: path);
      final c1 = Chat(
        id: 'c1',
        persona: Persona(name: 'Her', prompt: 'x', color: 0),
        msgs: [Msg(id: 'm1', out: false, text: 'readable', time: 1)],
      );
      await seed.saveChat(c1, 0, msgs: c1.msgs);
      await seed.close();
      final raw = await databaseFactory.openDatabase(path);
      await raw.insert('chats', {'id': 'bad', 'ord': 99, 'head': '{not json'});
      await raw.close();
    }

    test('a degraded read keeps the readable chats and the previous archive',
        () async {
      await dbWithBadHead(p.join(device.path, 'paradise.db'));
      final store = await boot();
      expect(store.loadReliable, isFalse,
          reason: 'a skipped head makes the load untrustworthy');
      expect(store.chats.map((c) => c.id), ['c1']);
      expect(store.chats.single.msgs.single.text, 'readable');

      final dir = Directory(p.join(device.path, 'degraded-out'));
      await dir.create();
      final fixed = File(p.join(dir.path, autoBackupName));
      await fixed.writeAsBytes([7, 7, 7]);
      store.debugBackupSink = DirBackupSink(dir);
      store.autoBackup.lastAt = 0;

      await store.debugAutoBackupTick(DateTime.now());
      expect(await fixed.readAsBytes(), [7, 7, 7],
          reason: 'the automatic tick must not overwrite a good archive');
      await store.backupNow();
      expect(await fixed.readAsBytes(), [7, 7, 7],
          reason: 'the immediate entry must not overwrite it either');
    });

    test('an unreadable database falls back to the blob but stays degraded',
        () async {
      final blocker = Directory(p.join(device.path, 'blocked-db'));
      await blocker.create();
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues({
        'chats': jsonEncode([
          {
            'id': 'c1',
            'persona': {'name': 'Her', 'prompt': 'x', 'color': 0},
            'msgs': [
              {'id': 'm1', 'out': false, 'text': 'from blob', 'time': 1},
            ],
          },
        ]),
        'onboarded': true,
        'autoBackup.fullAt': DateTime.now().millisecondsSinceEpoch,
      });
      final store = await Store.load(dbPath: blocker.path);
      addTearDown(store.shutdownForReplace);
      expect(store.loadReliable, isFalse);
      expect(store.chats.single.msgs.single.text, 'from blob');

      final dir = Directory(p.join(device.path, 'blob-out'));
      await dir.create();
      final fixed = File(p.join(dir.path, autoBackupName));
      await fixed.writeAsBytes([9]);
      store.debugBackupSink = DirBackupSink(dir);
      store.autoBackup.lastAt = 0;
      await store.debugAutoBackupTick(DateTime.now());
      expect(await fixed.readAsBytes(), [9]);
    });

    test('a damaged world-book store preserves the previous archive', () async {
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues({
        'chats': '[]',
        'world_books': '{broken',
        'onboarded': true,
        'autoBackup.fullAt': DateTime.now().millisecondsSinceEpoch,
      });
      final store = await boot();
      expect(store.loadReliable, isFalse);

      final dir = Directory(p.join(device.path, 'world-degraded-out'));
      await dir.create();
      final fixed = File(p.join(dir.path, autoBackupName));
      await fixed.writeAsBytes([4, 2]);
      store.debugBackupSink = DirBackupSink(dir);
      store.autoBackup.lastAt = 0;
      await store.debugAutoBackupTick(DateTime.now());

      expect(await fixed.readAsBytes(), [4, 2]);
    });

    test('a malformed imported persona warns and leaves auto backup eligible',
        () async {
      final store = await boot();
      final doc =
          parseJsonBackupArchive(await store.exportBackupArchive()).document;
      doc.personas.addAll([
        {'id': 'broken', 'name': 42},
        {'id': 'valid', 'name': 'Ada'},
      ]);
      final report = await store.importBackupArchive(
        buildJsonBackupArchive(document: doc),
        overwrite: true,
      );

      expect(report.warnings.single, contains('persona card'));
      expect(report.personas, 1);
      expect(store.loadReliable, isTrue);
      final sink = _RecordingSink();
      store.debugBackupSink = sink;
      await store.debugAutoBackupTick(DateTime.now());
      expect(sink.writes, 1);
      final saved = parseJsonBackupArchive(sink.bytes!).document;
      expect(saved.personas.single['id'], 'valid');
    });

    test('a healthy empty database is eligible and writes the archive',
        () async {
      final store = await boot();
      expect(store.loadReliable, isTrue);
      final sink = _RecordingSink();
      store.debugBackupSink = sink;
      await store.debugAutoBackupTick(DateTime.now());
      expect(sink.writes, 1);
      expect(looksLikeZip(sink.bytes!), isTrue);
    });

    test('a healthy database with a chat writes that chat into the archive',
        () async {
      final store = await boot();
      final chat = store.createChat('Her', 'p');
      chat.msgs.add(Msg(id: 'm1', out: false, text: 'hello', time: 1));
      expect(store.loadReliable, isTrue);
      final sink = _RecordingSink();
      store.debugBackupSink = sink;
      await store.debugAutoBackupTick(DateTime.now());
      expect(sink.writes, 1);
      final parsed = parseJsonBackupArchive(sink.bytes!);
      expect(parsed.document.chats.single['id'], chat.id);
    });

    test('HumanHub v2 settings and WorldStore edits mark change-mode dirty',
        () async {
      final store = await boot();
      final sink = _RecordingSink();
      store.debugBackupSink = sink;
      final t0 = DateTime.now();
      await store.debugAutoBackupTick(t0);
      expect(sink.writes, 1);

      // Human v2 settings change must mark dirty.
      store.human!.settings.proactive = !store.human!.settings.proactive;
      store.human!.changed(settings: true);
      await store.debugAutoBackupTick(t0.add(const Duration(seconds: 45)));
      expect(sink.writes, 2);

      // World book creation must mark dirty.
      await store.worldBooks.create(name: 'Eldoria');
      await store.debugAutoBackupTick(t0.add(const Duration(seconds: 90)));
      expect(sink.writes, 3);
      final parsed = parseJsonBackupArchive(sink.bytes!);
      expect((parsed.document.worldBooks!['items'] as List), hasLength(1));
    });
  });
}

class _RecordingSink implements BackupSink {
  _RecordingSink({this.onWrite});

  final Future<void> Function(int)? onWrite;
  int writes = 0;
  List<int>? bytes;

  @override
  Future<void> write(List<int> bytes) async {
    writes++;
    await onWrite?.call(writes);
    this.bytes = bytes;
  }

  @override
  Future<bool> exists() async => bytes != null;

  @override
  Future<List<int>?> read() async => bytes;
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/auto_backup.dart';
import 'package:paradise/data/backup_remote.dart';
import 'package:paradise/data/infrastructure/backup_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final at = DateTime(2026, 7, 1, 12);
  late SharedPreferences prefs;
  late _RecordingSink sink;
  late bool onboarded;
  late bool loadReliable;
  late int exports;
  late Uint8List archive;
  void Function()? onNotify;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sink = _RecordingSink();
    onboarded = true;
    loadReliable = true;
    exports = 0;
    archive = Uint8List.fromList([1, 2, 3]);
    onNotify = null;
  });

  BackupService build({FullBackupSink? fullSink}) => BackupService(
        prefs,
        onboarded: () => onboarded,
        loadReliable: () => loadReliable,
        exportArchive: () async {
          exports++;
          return archive;
        },
        notify: () => onNotify?.call(),
        sink: sink,
        fullSink: fullSink,
      )..load();

  test('loads the policy and blocks writes when the data is incomplete',
      () async {
    final previousAt =
        at.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
    await prefs.setString('autoBackup.mode', 'interval');
    await prefs.setInt('autoBackup.intervalMin', 30);
    await prefs.setInt('autoBackup.lastAt', previousAt);
    await prefs.setInt('autoBackup.fullAt', previousAt);
    await prefs.setString('backup.remoteDate', '2026-06-30');
    await prefs.setString('backup.remote', '{broken');
    sink.bytes = [7, 7, 7];

    final service = build();
    expect(service.autoBackup.mode, 'interval');
    expect(service.autoBackup.intervalMin, 30);
    expect(service.remoteBackup.isConfigured, isFalse);
    final remote = _RecordingRemote();
    await service.setRemoteBackup(_TestRemoteConfig(remote));

    onboarded = false;
    await service.tick(at: at);
    expect(exports, 0);
    onboarded = true;
    loadReliable = false;

    await service.tick(at: at);
    await service.backupNow();
    await expectLater(service.backupToRemoteNow(), throwsStateError);

    expect(exports, 0);
    expect(sink.writes, 0);
    expect(await service.readAutoBackup(), [7, 7, 7]);
    expect(service.autoBackup.lastAt, previousAt);
    expect(prefs.getInt('autoBackup.lastAt'), previousAt);
    expect(prefs.getInt('autoBackup.fullAt'), previousAt);
    expect(prefs.getString('backup.remoteDate'), '2026-06-30');
    expect(remote.uploads, isEmpty);
  });

  test('waits for the current write without losing edits made during it',
      () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    sink.onWrite = () async {
      if (sink.writes != 1) return;
      entered.complete();
      await release.future;
    };
    final service = build();
    final started = service.tick(at: at);
    await entered.future;

    var drained = false;
    final waiting = service.waitForWrites().then((_) => drained = true);
    archive = Uint8List.fromList([4]);
    service.markDirty();
    await service.tick(at: at.add(const Duration(seconds: 45)));
    expect(drained, isFalse);
    expect(exports, 1);

    release.complete();
    await started;
    await waiting;
    expect(sink.bytes, [1, 2, 3]);

    await service.tick(at: at.add(const Duration(seconds: 45)));
    expect(sink.bytes, [4]);
    expect(sink.writes, 2);
    await service.tick(at: at.add(const Duration(seconds: 90)));
    expect(exports, 2);
  });

  test('full snapshot skips the daily gap only on an immediate write',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final root = await useTempDocsDir('backup_service');
    addTearDown(() async => root.delete(recursive: true));
    await databaseFactory.setDatabasesPath(p.join(root.path, 'db'));
    final source = await Directory(p.join(root.path, 'source')).create();
    await File(p.join(source.path, 'note.txt')).writeAsString('snapshot');
    final fullSink = DirFullBackupSink(Directory(p.join(root.path, 'out')));
    final service = build(fullSink: fullSink)..debugBackupDocsDir = source;
    final recent = DateTime.now()
        .subtract(const Duration(minutes: 1))
        .millisecondsSinceEpoch;
    await prefs.setInt('autoBackup.fullAt', recent);

    await service.tick(at: at);
    expect(sink.writes, 1);
    expect(await service.hasFullBackupFile(), isFalse);
    expect(prefs.getInt('autoBackup.fullAt'), recent);

    await service.backupNow();
    expect(sink.writes, 2);
    expect(await service.hasFullBackupFile(), isTrue);
    expect(prefs.getInt('autoBackup.fullAt'), greaterThan(recent));
    final files = ZipDecoder().decodeBytes((await service.readFullBackup())!);
    expect(files.findFile('docs/note.txt'), isNotNull);
  });

  test('automatic remote upload reuses the written archive and is dated',
      () async {
    final service = build();
    final remote = _RecordingRemote();
    await service.setRemoteBackup(_TestRemoteConfig(remote));
    final config =
        jsonDecode(prefs.getString('backup.remote')!) as Map<String, dynamic>;
    expect(config['pass'], 'test-only credential');
    final sent = Completer<void>();
    onNotify = () {
      if (prefs.containsKey('backup.remoteDate') && !sent.isCompleted) {
        sent.complete();
      }
    };

    await service.tick(at: at);
    await sent.future;
    final day = prefs.getString('backup.remoteDate')!;
    expect(remote.uploads.single.name,
        'paradise-${day.replaceAll('-', '')}.$autoBackupExt');
    expect(remote.uploads.single.bytes, same(sink.bytes));
    expect(exports, 1);

    service.markDirty();
    await service.tick(at: at.add(const Duration(seconds: 45)));
    expect(sink.writes, 2);
    expect(remote.uploads, hasLength(1));

    expect((await service.testRemoteBackup()).ok, isTrue);
    final entries = await service.listRemoteBackups();
    expect(entries.map((entry) => entry.name),
        ['paradise-20260701.zip', 'legacy.json']);
    expect(await service.downloadRemoteBackup(entries.first.name), [5, 6]);
    expect(remote.downloaded, entries.first.name);
  });
}

class _RecordingSink implements BackupSink {
  List<int>? bytes;
  int writes = 0;
  Future<void> Function()? onWrite;

  @override
  Future<void> write(List<int> bytes) async {
    writes++;
    await onWrite?.call();
    this.bytes = bytes;
  }

  @override
  Future<bool> exists() async => bytes != null;

  @override
  Future<List<int>?> read() async => bytes;
}

class _TestRemoteConfig extends RemoteConfig {
  _TestRemoteConfig(this.target)
      : super(
            enabled: true,
            url: 'https://backup.example.test',
            pass: 'test-only credential');

  final RemoteBackup target;

  @override
  RemoteBackup build() => target;
}

class _RecordingRemote implements RemoteBackup {
  final uploads = <({String name, Uint8List bytes})>[];
  String? downloaded;

  @override
  String get label => 'Test backup';

  @override
  Future<RemoteResult> test() async => const RemoteResult(true, 'Writable.');

  @override
  Future<void> upload(Uint8List data, String name) async =>
      uploads.add((name: name, bytes: data));

  @override
  Future<List<RemoteEntry>> list() async => const [
        RemoteEntry(name: 'legacy.json', size: 1),
        RemoteEntry(name: 'z-not-a-backup.txt', size: 1),
        RemoteEntry(name: 'paradise-20260701.zip', size: 2),
      ];

  @override
  Future<Uint8List> download(String name) async {
    downloaded = name;
    return Uint8List.fromList([5, 6]);
  }
}

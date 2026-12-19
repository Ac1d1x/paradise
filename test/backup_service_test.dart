import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup/backup_module.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  BackupService build() => BackupService(
        prefs,
        onboarded: () => onboarded,
        loadReliable: () => loadReliable,
        exportArchive: () async {
          exports++;
          return archive;
        },
        notify: () => onNotify?.call(),
        sink: sink,
      )..load();

  test('forced writes distinguish skipped, failed and written', () async {
    final service = build()..paused = true;
    expect(await service.backupNow(), BackupResult.skipped);
    service.paused = false;
    sink.onWrite = () async => throw StateError('disk full');
    expect(await service.backupNow(), BackupResult.failed);
    sink.onWrite = null;
    expect(await service.backupNow(), BackupResult.written);
    await service.close();
    expect(await service.backupNow(), BackupResult.skipped);
  });

  test('loads the policy and blocks writes when the data is incomplete',
      () async {
    final previousAt =
        at.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
    await prefs.setString('autoBackup.mode', 'interval');
    await prefs.setInt('autoBackup.intervalMin', 30);
    await prefs.setInt('autoBackup.lastAt', previousAt);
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

  test('remote catch-up reuses the local archive and clears pending state',
      () async {
    final service = build();
    final remote = _RecordingRemote()..fail = true;
    await service.setRemoteBackup(_TestRemoteConfig(remote));
    await service.backupNow();
    await Future<void>.delayed(Duration.zero);
    expect(prefs.getBool('backup.remotePending'), isTrue);
    remote.fail = false;
    await service.tick();
    expect(prefs.containsKey('backup.remotePending'), isFalse);
    expect(remote.uploads, hasLength(1));
    expect(sink.writes, 1);
  });

  test('retention prunes only older daily archives after upload', () async {
    final service = build();
    final remote = _RecordingRemote()
      ..extra.addAll([
        'paradise-20000101.zip',
        'paradise-20000102.zip',
        'other.zip',
        'folder/paradise-20000101.zip'
      ]);
    await service.setRemoteBackup(_TestRemoteConfig(remote)..keepDaily = 2);
    await service.backupToRemoteNow();
    expect(remote.deleted, contains('paradise-20000101.zip'));
    expect(remote.deleted.every((name) => name.startsWith('paradise-2000')),
        isTrue);
  });

  test('automatic remote upload reuses the written archive and lists .zip only',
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
    expect(entries.map((entry) => entry.name), ['paradise-20260701.zip']);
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
  @override
  Future<void> delete(String name) async => deleted.add(name);
  final deleted = <String>[];
  final extra = <String>[];

  final uploads = <({String name, Uint8List bytes})>[];
  String? downloaded;

  @override
  String get label => 'Test backup';

  @override
  Future<RemoteResult> test() async => const RemoteResult(true, 'Writable.');

  bool fail = false;
  @override
  Future<void> upload(Uint8List data, String name) async {
    if (fail) throw StateError('offline');
    uploads.add((name: name, bytes: data));
  }

  @override
  Future<List<RemoteEntry>> list() async => [
        for (final name in extra) RemoteEntry(name: name, size: 1),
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

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup/backup_module.dart';
import 'package:paradise/data/backup/backup_module.dart'
    show DirFullBackupSink, autoBackupName, fullBackupName;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// The full snapshot is the one backup that must scale to the whole data
/// directory: a workspace environment under docs is gigabytes, so the build
/// streams file by file into a zip on disk instead of holding the archive in
/// the heap, and the ticks that trigger it cannot afford to also fold the
/// previous snapshot back in.
void main() {
  group('buildToFile', () {
    late Directory docs;
    late Directory dbDir;
    late Directory tmp;

    setUp(() async {
      docs = await Directory.systemTemp.createTemp('fullbackup_docs');
      dbDir = await Directory.systemTemp.createTemp('fullbackup_db');
      tmp = await Directory.systemTemp.createTemp('fullbackup_tmp');
    });

    tearDown(() async {
      for (final d in [docs, dbDir, tmp]) {
        try {
          await d.delete(recursive: true);
        } catch (_) {}
      }
    });

    test('carries the docs tree, the database and a prefs dump', () async {
      await File(p.join(docs.path, 'paradise.db-note.txt')).writeAsString('hi');
      await Directory(p.join(docs.path, 'avatars')).create();
      await File(p.join(docs.path, 'avatars', 'a.png'))
          .writeAsBytes([1, 2, 3, 4]);
      await File(p.join(dbDir.path, 'paradise.db'))
          .writeAsBytes(List.filled(64, 7));
      await File(p.join(dbDir.path, 'paradise.db-wal')).writeAsBytes([9, 9]);

      final zip = await FullBackup.buildToFile(
        docs: docs,
        dbDir: dbDir,
        prefs: const {'apiKey': 'sk-test', 'theme': 2},
        tmp: tmp,
      );

      final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
      final names =
          archive.files.where((f) => f.isFile).map((f) => f.name).toSet();
      expect(names, contains(FullBackup.prefsEntry));
      expect(names, contains('docs/paradise.db-note.txt'));
      expect(names, contains('docs/avatars/a.png'));
      expect(names, contains('db/paradise.db'));
      expect(names, contains('db/paradise.db-wal'));
      expect(names, isNot(contains('db/paradise.db-shm')));

      final prefs =
          archive.files.firstWhere((f) => f.name == FullBackup.prefsEntry);
      expect(jsonDecode(utf8.decode(prefs.content)),
          {'apiKey': 'sk-test', 'theme': 2});
    });

    test('a large file streams through without buffering it whole', () async {
      // an in-memory Archive would need these bytes twice (raw + zip); the
      // streaming encoder writes straight to the temp file.
      final big = File(p.join(docs.path, 'big.bin'));
      final rnd = math.Random(7);
      final bytes =
          List<int>.generate(2 * 1024 * 1024, (_) => rnd.nextInt(256));
      await big.writeAsBytes(bytes, flush: true);

      final zip = await FullBackup.buildToFile(
          docs: docs, dbDir: dbDir, prefs: {}, tmp: tmp);

      expect(await zip.exists(), isTrue);
      final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
      final entry = archive.files.firstWhere((f) => f.name == 'docs/big.bin');
      expect(entry.size, bytes.length);
      expect(entry.content.length, bytes.length,
          reason: 'random bytes come back whole');
    });

    test('the previous snapshot is never folded into the next one', () async {
      final backupDir = Directory(p.join(docs.path, 'backup'));
      await backupDir.create();
      await File(p.join(backupDir.path, fullBackupName))
          .writeAsBytes(List.filled(4096, 1));
      await File(p.join(backupDir.path, 'paradise_autobackup.json'))
          .writeAsString('{}');
      await File(p.join(backupDir.path, autoBackupName))
          .writeAsBytes([1, 2, 3]);
      await File(
              p.join(backupDir.path, 'paradise_autobackup-20261006-120000.zip'))
          .writeAsBytes([4, 5, 6]);
      await File(p.join(backupDir.path, 'keep_me.txt')).writeAsString('keep');

      final zip = await FullBackup.buildToFile(
          docs: docs, dbDir: dbDir, prefs: {}, tmp: tmp);

      final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
      expect(archive.files.where((f) => f.isFile).map((f) => f.name),
          unorderedEquals([FullBackup.prefsEntry, 'docs/backup/keep_me.txt']));
    });

    test('the Linux environment is never folded into a snapshot', () async {
      await File(p.join(docs.path, 'keep.txt')).writeAsString('keep');
      await Directory(p.join(docs.path, 'environment', 'alpine', 'rootfs',
              'bin'))
          .create(recursive: true);
      await File(p.join(docs.path, 'environment', 'alpine', 'rootfs', 'bin',
              'sh'))
          .writeAsString('busybox');
      await File(p.join(docs.path, 'environment-notes.txt'))
          .writeAsString('not the environment');

      final zip = await FullBackup.buildToFile(
          docs: docs, dbDir: dbDir, prefs: {}, tmp: tmp);

      final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
      expect(
          archive.files.where((f) => f.isFile).map((f) => f.name),
          unorderedEquals([
            FullBackup.prefsEntry,
            'docs/keep.txt',
            'docs/environment-notes.txt',
          ]));
    });

    test('isBackupArtifact only matches our own outputs', () {
      expect(FullBackup.isBackupArtifact('backup/paradise_full.zip'), isTrue);
      expect(FullBackup.isBackupArtifact('backup/paradise_full-1700000000.zip'),
          isTrue);
      expect(FullBackup.isBackupArtifact('backup/paradise_autobackup.json'),
          isTrue);
      expect(FullBackup.isBackupArtifact('backup/$autoBackupName'), isTrue);
      expect(
          FullBackup.isBackupArtifact(
              r'backup\paradise_autobackup-20261006-120000.zip'),
          isTrue);
      expect(FullBackup.isBackupArtifact('backup/keep_me.txt'), isFalse);
      expect(FullBackup.isBackupArtifact('paradise_full_notes.md'), isFalse,
          reason:
              'a user file that merely starts with the prefix is not an artifact');
      expect(
          FullBackup.isBackupArtifact(
              'workspace/environments/arch/rootfs/libc.so'),
          isFalse);
    });

    test('isExcluded only matches the environment subtree', () {
      expect(FullBackup.isExcluded('environment'), isTrue);
      expect(FullBackup.isExcluded('environment/alpine/rootfs/bin/sh'), isTrue);
      expect(FullBackup.isExcluded(r'environment\alpine\rootfs\bin\sh'),
          isTrue);
      expect(FullBackup.isExcluded('environment-notes.txt'), isFalse);
      expect(FullBackup.isExcluded('workspace/environment/notes.txt'), isFalse);
    });
  });

  group('runFullBackupJob', () {
    test('builds from paths and a prefs dump, as an isolate would', () async {
      final docs = await Directory.systemTemp.createTemp('fullbackup_job_docs');
      final dbDir = await Directory.systemTemp.createTemp('fullbackup_job_db');
      final tmp = await Directory.systemTemp.createTemp('fullbackup_job_tmp');
      try {
        await File(p.join(docs.path, 'note.txt')).writeAsString('one');
        await File(p.join(dbDir.path, 'paradise.db')).writeAsBytes([1, 2]);
        final zip = await runFullBackupJob(FullBackupJob(
          docsPath: docs.path,
          dbDirPath: dbDir.path,
          tmpPath: tmp.path,
          prefs: {'k': 'v'},
        ));
        expect(zip, isNotNull);
        final archive = ZipDecoder().decodeBytes(await zip!.readAsBytes());
        final names =
            archive.files.where((f) => f.isFile).map((f) => f.name).toSet();
        expect(
            names,
            containsAll(
                {'docs/note.txt', 'db/paradise.db', FullBackup.prefsEntry}));
      } finally {
        for (final d in [docs, dbDir, tmp]) {
          try {
            await d.delete(recursive: true);
          } catch (_) {}
        }
      }
    });
  });

  group('restore', () {
    test('does not restore an environment from an older snapshot', () async {
      final root =
          await Directory.systemTemp.createTemp('fullbackup_restore_env');
      addTearDown(() => root.delete(recursive: true));
      final docs = await Directory(p.join(root.path, 'docs')).create();
      final dbDir = await Directory(p.join(root.path, 'db')).create();
      final archive = Archive()
        ..addFile(ArchiveFile.bytes(
            'docs/environment/alpine/rootfs/bin/sh', [1, 2, 3]))
        ..addFile(ArchiveFile.bytes('docs/environment-notes.txt', [4]))
        ..addFile(ArchiveFile.bytes('docs/keep.txt', [5]));
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();

      final n = await FullBackup.restore(ZipEncoder().encodeBytes(archive),
          docs: docs, dbDir: dbDir, sp: sp);

      expect(n, 2);
      expect(await File(p.join(docs.path, 'keep.txt')).readAsBytes(), [5]);
      expect(await File(p.join(docs.path, 'environment-notes.txt')).readAsBytes(),
          [4]);
      expect(
          await File(p.join(docs.path, 'environment', 'alpine', 'rootfs', 'bin',
                  'sh'))
              .exists(),
          isFalse);
    });

    test(
        'ignores unrelated and unsafe entries, and restores WAL before a reversed main entry',
        () async {
      final root =
          await Directory.systemTemp.createTemp('fullbackup_restore_order');
      addTearDown(() => root.delete(recursive: true));
      final docs = await Directory(p.join(root.path, 'docs')).create();
      final dbDir = await Directory(p.join(root.path, 'db')).create();
      for (final name in FullBackup.dbNames) {
        await File(p.join(dbDir.path, name)).writeAsBytes([1]);
      }
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('db/paradise.db-wal', [7, 8]))
        ..addFile(ArchiveFile.bytes('db/paradise.db', [4, 5, 6]))
        ..addFile(ArchiveFile.bytes('db/other.db', [6]))
        ..addFile(ArchiveFile.bytes('docs/valid.txt', [9]))
        ..addFile(ArchiveFile.bytes('docs/../escaped.txt', [9]))
        ..addFile(ArchiveFile.bytes('junk/unknown.txt', [9]))
        ..addFile(ArchiveFile.bytes('x', [9]));
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      final n = await FullBackup.restore(ZipEncoder().encodeBytes(archive),
          docs: docs, dbDir: dbDir, sp: sp);
      expect(n, 3);
      expect(await File(p.join(docs.path, 'valid.txt')).readAsBytes(), [9]);
      expect(await File(p.join(docs.path, 'unknown.txt')).exists(), isFalse);
      expect(await File(p.join(root.path, 'escaped.txt')).exists(), isFalse);
      expect(await File(p.join(dbDir.path, 'other.db')).exists(), isFalse);
      expect(await File(p.join(dbDir.path, 'paradise.db')).readAsBytes(),
          [4, 5, 6]);
      expect(await File(p.join(dbDir.path, 'paradise.db-wal')).readAsBytes(),
          [7, 8]);
      expect(
          await File(p.join(dbDir.path, 'paradise.db-shm')).exists(), isFalse);
    });

    test('puts files and prefs back exactly', () async {
      final docs = await Directory.systemTemp.createTemp('fullbackup_src_docs');
      final dbDir = await Directory.systemTemp.createTemp('fullbackup_src_db');
      final tmp = await Directory.systemTemp.createTemp('fullbackup_src_tmp');
      final targetDocs =
          await Directory.systemTemp.createTemp('fullbackup_dst_docs');
      final targetDb =
          await Directory.systemTemp.createTemp('fullbackup_dst_db');
      try {
        await File(p.join(docs.path, 'hello.txt')).writeAsString('world');
        await File(p.join(dbDir.path, 'paradise.db')).writeAsBytes([4, 5, 6]);
        await File(p.join(dbDir.path, 'paradise.db-wal')).writeAsBytes([7, 8]);

        final zip = await FullBackup.buildToFile(
          docs: docs,
          dbDir: dbDir,
          prefs: {'token': 'abc', 'count': 3},
          tmp: tmp,
        );

        SharedPreferences.resetStatic();
        SharedPreferences.setMockInitialValues({'stale': 'gone'});
        final sp = await SharedPreferences.getInstance();
        final n = await FullBackup.restore(await zip.readAsBytes(),
            docs: targetDocs, dbDir: targetDb, sp: sp);
        expect(n, 3,
            reason: 'hello + db + wal; the prefs ride outside the count');
        expect(await File(p.join(targetDocs.path, 'hello.txt')).readAsString(),
            'world');
        expect(await File(p.join(targetDb.path, 'paradise.db')).readAsBytes(),
            [4, 5, 6]);
        expect(
            await File(p.join(targetDb.path, 'paradise.db-wal')).readAsBytes(),
            [7, 8]);
        expect(
            await File(p.join(targetDocs.path, FullBackup.prefsEntry)).exists(),
            isFalse);
        expect(sp.getString('token'), 'abc');
        expect(sp.getInt('count'), 3);
        expect(sp.containsKey('stale'), isFalse,
            reason: 'exact restore drops unknown keys');
      } finally {
        for (final d in [docs, dbDir, tmp, targetDocs, targetDb]) {
          try {
            await d.delete(recursive: true);
          } catch (_) {}
        }
      }
    });
  });

  test('DirFullBackupSink replaces only after a successful staged copy',
      () async {
    final root = await Directory.systemTemp.createTemp('fullbackup_sink');
    addTearDown(() => root.delete(recursive: true));
    final backup = Directory(p.join(root.path, 'backup'));
    final sink = DirFullBackupSink(backup);
    final source = File(p.join(root.path, 'source.zip'));
    await source.writeAsBytes([1, 2]);
    await sink.writeFile(source);
    await source.delete();
    await expectLater(
        sink.writeFile(source), throwsA(isA<FileSystemException>()));
    expect(await sink.read(), [1, 2]);
    expect(await backup.list().map((entry) => p.basename(entry.path)).toList(),
        [fullBackupName]);
    await sink.writeFile(await source.writeAsBytes([3, 4]));
    expect(await sink.read(), [3, 4]);
  });
}

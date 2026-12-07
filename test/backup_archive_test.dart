import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup.dart';
import 'package:paradise/data/backup_archive.dart';

void main() {
  final exportedAt = DateTime.utc(2026, 10, 6, 12, 30);
  final asset = BackupArchiveAsset(
      name: r'C:\docs\wall.png', bytes: Uint8List.fromList([1, 2, 3, 4]));

  Uint8List sample() => buildJsonBackupArchive(
        document: BackupDoc(
          version: backupArchiveVersion,
          appVersion: '1.0.4',
          exportedAt: exportedAt,
          chats: [
            {
              'id': 'a/b',
              'persona': {'name': 'Her {x}', 'prompt': 'hi\nbye'}
            },
            {'id': 'a_b', 'msgs': []},
          ],
          personas: [
            {'id': 'p1', 'name': 'Me'}
          ],
          settings: {'dark': true, 'textSize': 15.0},
          ai: null,
          human: {
            'mcp': [
              {'token': 'not for the archive'}
            ]
          },
          tasks: null,
          wallet: null,
          stickers: null,
          memory: null,
        ),
        assets: [asset],
        missing: ['/gone/avatar.png'],
      );

  test('v2 writes manifest, per-chat JSON documents and hashed attachments',
      () {
    final zip = sample();
    expect(looksLikeZip(zip), isTrue);
    expect(hasV2Manifest(zip), isTrue);
    final archive = ZipDecoder().decodeBytes(zip);
    final manifest =
        jsonDecode(utf8.decode(archive.find('manifest.json')!.content));
    expect(manifest, {
      'kind': 'paradise.backup',
      'version': 2,
      'app': '1.0.4',
      'exportedAt': exportedAt.toIso8601String(),
      'files': [
        {'path': asset.path, 'size': 4, 'sha': asset.sha}
      ],
      'missing': ['/gone/avatar.png'],
    });
    expect(asset.path, matches(r'^files/[0-9a-f]{12}_wall\.png$'));
    expect(archive.files.where((file) => file.name.startsWith('chats/')),
        hasLength(2));

    final parsed = parseJsonBackupArchive(zip);
    expect(parsed.document.version, backupArchiveVersion);
    expect(parsed.document.appVersion, '1.0.4');
    expect(parsed.document.exportedAt, exportedAt);
    expect(parsed.document.chats.map((chat) => chat['id']), ['a/b', 'a_b']);
    expect(parsed.document.chats.first['persona'],
        {'name': 'Her {x}', 'prompt': 'hi\nbye'});
    expect(parsed.document.settings, {'dark': true, 'textSize': 15.0});
    expect(parsed.document.human!['mcp'], isEmpty);
    expect(parsed.assets[asset.path], [1, 2, 3, 4]);
    expect(parsed.missing, ['/gone/avatar.png']);
    expect(parsed.warnings, isEmpty);
  });

  test('a SHA mismatch is reported and the damaged asset is not restored', () {
    final zip = ZipDecoder().decodeBytes(sample());
    final changed = Archive();
    for (final entry in zip.files) {
      changed.addFile(entry.name == asset.path
          ? ArchiveFile.bytes(asset.path, [4, 3, 2, 1])
          : entry);
    }
    final bytes = ZipEncoder().encodeBytes(changed);
    final parsed = parseJsonBackupArchive(bytes);
    expect(parsed.document.chats, hasLength(2));
    expect(parsed.assets, isEmpty);
    expect(parsed.warnings.single, contains('damaged in transit'));
    expect(readBackupExportedAt(bytes), exportedAt);
  });

  test(
      'date preview still works when another entry has corrupt compressed data',
      () {
    final bytes = sample();
    final directory = ZipDirectory()..read(InputMemoryStream(bytes));
    final chat = directory.fileHeaders
        .firstWhere((entry) => entry.filename.startsWith('chats/'));
    bytes.fillRange(
        chat.localHeaderOffset + 30 + chat.filename.length,
        chat.localHeaderOffset +
            30 +
            chat.filename.length +
            chat.compressedSize,
        0xff);
    expect(readBackupExportedAt(bytes), exportedAt);
    final parsed = parseJsonBackupArchive(bytes);
    expect(parsed.document.chats, hasLength(1));
    expect(parsed.warnings.single, contains('could not be read'));
  });

  test('v1 date preview reads only backup.json inside a legacy ZIP', () {
    final backup = utf8
        .encode(buildBackup(chats: [], personas: [], exportedAt: exportedAt));
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('backup.json', backup))
      ..addFile(ArchiveFile.bytes('assets.json', utf8.encode('broken json')));
    final bytes = ZipEncoder().encodeBytes(archive);
    expect(hasV2Manifest(bytes), isFalse);
    expect(readBackupExportedAt(bytes)!.isAtSameMomentAs(exportedAt), isTrue);
    expect(readBackupExportedAt(backup)!.isAtSameMomentAs(exportedAt), isTrue);
    expect(() => parseJsonBackupArchive(bytes), throwsFormatException);
  });

  test('rejects traversal entries before restoring any data', () {
    final archive = ZipDecoder().decodeBytes(sample())
      ..addFile(ArchiveFile.bytes('files/../escaped.png', [7]));
    final bytes = ZipEncoder().encodeBytes(archive);
    expect(() => parseJsonBackupArchive(bytes), throwsFormatException);
  });

  test('foreign files are not supported backups', () {
    expect(hasV2Manifest([1, 2, 3]), isFalse);
    expect(readBackupExportedAt([1, 2, 3]), isNull);
    expect(() => parseJsonBackupArchive([1, 2, 3]), throwsFormatException);
    final bytes = ZipEncoder()
        .encodeBytes(Archive()..addFile(ArchiveFile.bytes('other.json', [1])));
    expect(readBackupExportedAt(bytes), isNull);
    expect(() => parseJsonBackupArchive(bytes), throwsFormatException);
  });

  test('chat file names cannot collide after escaping punctuation', () {
    expect(safeChatFileName('a/b'), isNot(safeChatFileName('a_b')));
    expect(safeChatFileName('../../etc'), isNot(contains('/')));
  });
}

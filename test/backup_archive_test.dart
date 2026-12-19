import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup/backup_module.dart';

void main() {
  final exportedAt = DateTime.utc(2026, 10, 6, 12, 30);
  final asset = BackupArchiveAsset(
      name: r'C:\docs\wall.png', bytes: Uint8List.fromList([1, 2, 3, 4]));

  Uint8List sample({
    Map<String, dynamic>? secretPool,
    Map<String, dynamic>? worldBooks,
    List<Map<String, dynamic>>? skills,
    Map<String, Map<String, Uint8List>> skillFiles = const {},
  }) =>
      buildJsonBackupArchive(
        document: BackupDoc(
          version: backupArchiveVersion,
          appVersion: '1.10.0',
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
          secretPool: secretPool,
          worldBooks: worldBooks,
          skills: skills,
          human: {
            'mcp': [
              {'token': 'not for the archive'}
            ]
          },
          tasks: null,
          stickers: null,
        ),
        assets: [asset],
        skillFiles: skillFiles,
        missing: ['/gone/avatar.png'],
      );

  test('65 MiB skill resources are rejected on both sides of v2', () {
    final md = utf8.encode('instructions');
    final tooBig = Uint8List(65 * 1024 * 1024);
    Uint8List pack(Uint8List data) => sample(skills: [
          {'id': 'demo'}
        ], skillFiles: {
          'demo': {'SKILL.md': md, 'resource': data}
        });
    expect(() => pack(tooBig), throwsStateError);
    final archive = ZipDecoder().decodeBytes(pack(Uint8List(1)));
    archive.addFile(ArchiveFile.bytes('skills/demo/resource', tooBig));
    final legacy = ZipEncoder().encodeBytes(archive);
    expect(() => parseJsonBackupArchive(legacy), throwsFormatException);
  });

  test('dropping a listed skill file invalidates the archive', () {
    final bytes = sample(skills: [
      {'id': 's'}
    ], skillFiles: {
      's': {'SKILL.md': utf8.encode('body'), 'extra': Uint8List(4)}
    });
    final archive = ZipDecoder().decodeBytes(bytes);
    archive.removeFile(archive.find('skills/s/extra')!);
    expect(() => parseJsonBackupArchive(ZipEncoder().encodeBytes(archive)),
        throwsFormatException);
  });

  test(
      'v2 writes manifest, per-chat JSON, world books, skills, secrets & assets',
      () {
    final zip = sample(
      secretPool: {
        'openai': [
          {'secret': 'sk-test-1', 'label': 'Primary', 'enabled': true}
        ]
      },
      worldBooks: {
        'budgetK': 6,
        'items': [
          {'id': 'wb_1', 'name': 'Lore', 'entries': []}
        ]
      },
      skills: [
        {'id': 'demo-skill', 'enabled': true, 'useCount': 2, 'source': 'paste'}
      ],
      skillFiles: {
        'demo-skill': {
          'SKILL.md':
              Uint8List.fromList(utf8.encode('---\nname: Demo\n---\nhi')),
          'notes/extra.txt': Uint8List.fromList(utf8.encode('extra')),
        }
      },
    );
    expect(looksLikeZip(zip), isTrue);
    expect(hasV2Manifest(zip), isTrue);
    final archive = ZipDecoder().decodeBytes(zip);
    final manifest =
        jsonDecode(utf8.decode(archive.find('manifest.json')!.content));
    expect(manifest, {
      'kind': 'paradise.backup',
      'version': 2,
      'app': '1.10.0',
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
    expect(parsed.document.appVersion, '1.10.0');
    expect(parsed.document.exportedAt, exportedAt);
    expect(parsed.document.chats.map((chat) => chat['id']), ['a/b', 'a_b']);
    expect(parsed.document.chats.first['persona'],
        {'name': 'Her {x}', 'prompt': 'hi\nbye'});
    expect(parsed.document.settings, {'dark': true, 'textSize': 15.0});
    expect(parsed.document.human!.containsKey('mcp'), isFalse);
    expect(parsed.document.worldBooks!['budgetK'], 6);
    expect(parsed.document.skills!.single['id'], 'demo-skill');
    expect(
      utf8.decode(parsed.skillFiles['demo-skill']!['notes/extra.txt']!),
      'extra',
    );
    expect(parsed.document.secretPool!['openai'], hasLength(1));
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

  test('legacy plain JSON and backup.json ZIP are rejected', () {
    final plainJson = utf8.encode(jsonEncode({
      'kind': 'lib3.backup',
      'version': 1,
      'sections': {'chats': []},
    }));
    expect(hasV2Manifest(plainJson), isFalse);
    expect(readBackupExportedAt(plainJson), isNull);
    expect(() => parseJsonBackupArchive(plainJson), throwsFormatException);

    final legacyZip = ZipEncoder().encodeBytes(
      Archive()..addFile(ArchiveFile.bytes('backup.json', plainJson)),
    );
    expect(hasV2Manifest(legacyZip), isFalse);
    expect(readBackupExportedAt(legacyZip), isNull);
    expect(() => parseJsonBackupArchive(legacyZip), throwsFormatException);
  });

  test('rejects traversal entries before restoring any data', () {
    final archive = ZipDecoder().decodeBytes(sample())
      ..addFile(ArchiveFile.bytes('files/../escaped.png', [7]));
    final bytes = ZipEncoder().encodeBytes(archive);
    expect(() => parseJsonBackupArchive(bytes), throwsFormatException);
  });

  test('rejects future manifest versions cleanly', () {
    final zip = ZipDecoder().decodeBytes(sample());
    final changed = Archive();
    for (final entry in zip.files) {
      if (entry.name == 'manifest.json') {
        final m =
            jsonDecode(utf8.decode(entry.content)) as Map<String, dynamic>;
        m['version'] = backupArchiveVersion + 1;
        changed.addFile(
            ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(m))));
      } else {
        changed.addFile(entry);
      }
    }
    final bytes = ZipEncoder().encodeBytes(changed);
    expect(
      () => parseJsonBackupArchive(bytes),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains('Update the app'))),
    );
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

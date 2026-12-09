import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup/backup_module.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/picked_files.dart';
import 'package:paradise/data/storage_report.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_paths.dart';

/// Picker files live in the OS cache. A sent attachment or a saved avatar must
/// be copied into documents before anything points at it, and the explicit
/// cache sweep must not delete an older reference that is still in the cache.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  late Directory tmp;

  setUp(() async {
    docs = await useTempDocsDir('picked_files_test');
    tmp = Directory(p.join(docs.path, 'tmp'))..createSync(recursive: true);
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    try {
      await docs.delete(recursive: true);
    } catch (_) {}
  });

  File cacheFile(String name, List<int> bytes) {
    final f = File(p.join(tmp.path, name));
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(bytes);
    return f;
  }

  test('a cached attachment is copied into documents and survives its source',
      () async {
    final source = cacheFile('photos/pick 1.jpg', [1, 2, 3, 4, 5]);

    final stored = await persistAttachment(source.path);
    expect(stored, isNotNull);
    final path = stored!;
    expect(path, isNot(source.path));
    expect(p.isWithin(p.join(docs.path, 'attachments'), path), isTrue);
    expect(await File(path).readAsBytes(), [1, 2, 3, 4, 5]);

    // The picker's cache file is still there until something clears it; once
    // it is gone, the reference the message will store still has the bytes.
    await source.delete();
    expect(await File(path).readAsBytes(), [1, 2, 3, 4, 5]);
  });

  test('two picks of the same name get distinct managed files', () async {
    final source = cacheFile('same.jpg', [1]);
    final first = await persistAttachment(source.path);
    source.writeAsBytesSync([2]);
    final second = await persistAttachment(source.path);

    expect(first, isNotNull);
    expect(second, isNotNull);
    expect(first, isNot(second));
    final firstPath = first!;
    final secondPath = second!;
    expect(await File(firstPath).readAsBytes(), [1]);
    expect(await File(secondPath).readAsBytes(), [2]);
  });

  test('an avatar lands in its own managed directory', () async {
    final source = cacheFile('faces/me.png', [9, 8, 7]);
    final stored = await persistAvatar(source.path);

    expect(stored, isNotNull);
    final path = stored!;
    expect(p.isWithin(p.join(docs.path, 'avatars'), path), isTrue);
    expect(await File(path).readAsBytes(), [9, 8, 7]);
  });

  test('an already persistent path is returned untouched', () async {
    final existing = File(p.join(docs.path, 'external', 'cache', 'old.jpg'));
    existing.parent.createSync(recursive: true);
    existing.writeAsBytesSync([4, 5, 6]);

    final stored = await persistAttachment(existing.path);
    expect(stored, existing.path);
    expect(Directory(p.join(docs.path, 'attachments')).existsSync(), isFalse,
        reason: 'a non-cache path must not be copied');
  });

  test('a missing cache source fails without leaving a partial file', () async {
    final missing = p.join(tmp.path, 'gone.jpg');
    expect(await persistAttachment(missing), isNull);
    final dir = Directory(p.join(docs.path, 'attachments'));
    if (dir.existsSync()) {
      expect(dir.listSync().where((e) => e.path.endsWith('.part')), isEmpty);
    }
  });

  test('explicit cache clear keeps files the store still references', () async {
    final kept = cacheFile('uuid-1/photo.jpg', [1, 2, 3, 4]);
    final chatWall = cacheFile('uuid-2/chat.jpg', [5, 6]);
    final avatar = cacheFile('uuid-3/face.png', [7]);
    final globalWall = cacheFile('uuid-4/global.jpg', [8, 9]);
    final drop = cacheFile('uuid-5/drop.bin', List<int>.filled(11, 1));

    final store = await Store.load();
    final chat = Chat(
        id: 'c1',
        persona:
            Persona(name: 'P', prompt: 'x', color: 0, avatarPath: avatar.path),
        wallpaperPath: chatWall.path);
    chat.msgs.add(Msg(
        id: 'm1',
        out: true,
        text: '',
        time: 0,
        kind: MsgKind.photo,
        data: {'path': kept.path}));
    store.chats.add(chat);
    store.personas
        .add(UserPersona(id: 'u1', name: 'U', avatarPath: avatar.path));
    store.wallpaperPath = globalWall.path;

    final refs = referencedMediaPaths(store);
    expect(
        refs,
        containsAll([
          kept.path,
          chatWall.path,
          avatar.path,
          globalWall.path,
        ]));
    expect(store.userAvatar, avatar.path);

    final freed = await clearCache(keep: refs);
    expect(File(kept.path).existsSync(), isTrue);
    expect(File(chatWall.path).existsSync(), isTrue);
    expect(File(avatar.path).existsSync(), isTrue);
    expect(File(globalWall.path).existsSync(), isTrue);
    expect(File(drop.path).existsSync(), isFalse);
    expect(freed, 11);
  });

  test('the full backup carries the new managed directories', () async {
    final db = await Directory.systemTemp.createTemp('picked_media_db');
    final outTmp = await Directory.systemTemp.createTemp('picked_media_tmp');
    addTearDown(() async {
      for (final d in [db, outTmp]) {
        try {
          await d.delete(recursive: true);
        } catch (_) {}
      }
    });

    Directory(p.join(docs.path, 'attachments')).createSync(recursive: true);
    File(p.join(docs.path, 'attachments', 'a.jpg')).writeAsBytesSync([1, 2]);
    Directory(p.join(docs.path, 'avatars')).createSync(recursive: true);
    File(p.join(docs.path, 'avatars', 'b.png')).writeAsBytesSync([3]);

    final zip = await FullBackup.buildToFile(
        docs: docs, dbDir: db, prefs: const {}, tmp: outTmp);
    final names = ZipDecoder()
        .decodeBytes(await zip.readAsBytes())
        .files
        .where((f) => f.isFile)
        .map((f) => f.name)
        .toSet();
    expect(names, contains('docs/attachments/a.jpg'));
    expect(names, contains('docs/avatars/b.png'));
    await zip.delete();
  });
}

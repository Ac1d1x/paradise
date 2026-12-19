import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/catalog_file.dart';
import 'package:paradise/data/ai/registry.dart';
import 'package:paradise/data/ai/model_catalog.dart';
import 'package:paradise/data/skills/skill_store.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('startup');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() async => root.delete(recursive: true));

  test(
      'catalog migration verifies all capability flags, preserves TTL and tolerates corruption',
      () async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode({
      'v': 3,
      'at': 1234,
      'data': {
        'vendor': {
          'api': 'https://api.vendor.example',
          'models': {
            'one': {
              'name': 'Name',
              'reasoning': true,
              'limit': {'context': 123, 'output': 45},
              'modalities': {
                'input': ['pdf', 'image', 'video']
              },
              'other': 'discard'
            }
          }
        }
      }
    });
    await prefs.setString('ai.catalog', raw);
    final cache = (await CatalogFile.open(prefs, directory: root))!;
    expect(prefs.containsKey('ai.catalog'), isFalse);
    final compact = await cache.file.readAsString();
    expect(compact, isNot(contains('discard')));
    final restored = decodeCatalogCache(compact)!;
    expect(restored.at, 1234);
    final model = restored.data['vendor']!.models['one']!;
    expect([
      model.n,
      model.c,
      model.max,
      model.r,
      model.vision,
      model.video,
      model.pdf
    ], [
      'Name',
      123,
      45,
      true,
      true,
      true,
      true
    ]);
    await cache.close();
    await cache.file.writeAsString('{');
    final next = (await CatalogFile.open(prefs, directory: root))!;
    expect(decodeCatalogCache(AiRegistryCache.read()), isNull);
    expect(await next.file.exists(), isFalse);
    final replacement = encodeCatalogCache({
      'vendor': CatalogProvider(
          'Vendor',
          {
            'one': const CatalogModel('Name', 123, 45, true, true,
                video: true, pdf: true),
          },
          'https://api.vendor.example'),
    }, 2345);
    AiRegistryCache.write(replacement);
    AiRegistryCache.write(encodeCatalogCache({
      'vendor': CatalogProvider(
          'Vendor',
          {
            'one': const CatalogModel('Name', 124, 45, true, true,
                video: true, pdf: true),
          },
          'https://api.vendor.example'),
    }, 3456));
    await next.close();
    expect(decodeCatalogCache(await next.file.readAsString())!.at, 3456);
    AiRegistryCache.reader = null;
    AiRegistryCache.writer = null;
    resetCatalog();
    final fallback =
        await CatalogFile.open(prefs, directory: root, useDisk: false);
    expect(fallback, isNull);
    AiRegistryCache.write(replacement);
    expect(decodeCatalogCache(prefs.getString('ai.catalog'))!.at, 2345);
    AiRegistryCache.reader = null;
    AiRegistryCache.writer = null;
    resetCatalog();
  });

  test('empty and unchanged skill rescans do not dirty backup state', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = await SkillStore.load(prefs, dir: root);
    var changes = 0;
    var backupChanges = 0;
    store.addListener(() => changes++);
    store.onBackupDirty = () => backupChanges++;
    await store.rescan();
    expect(changes, 0);
    expect(backupChanges, 0);
    await Directory(p.join(root.path, 'one')).create();
    await File(p.join(root.path, 'one', 'SKILL.md'))
        .writeAsString('---\nname: One\ndescription: First\n---\nBody');
    await store.rescan();
    expect(store.skills.map((skill) => skill.name), ['One']);
    expect(backupChanges, 1);
    final notifications = changes;
    await store.rescan();
    expect(changes, notifications);
    expect(backupChanges, 1);
  });

  test(
      'batched load preserves dense ordinals across boundaries and subsequent appends',
      () async {
    final path = p.join(root.path, 'batch.db');
    final first = await Store.load(dbPath: path);
    for (final name in ['first', 'second']) {
      final chat = first.createChat(name, 'p');
      for (var i = 0; i < 530; i++) {
        first.addOut(chat, text: '$name/$i');
      }
    }
    await first.shutdownForReplace();
    final second = await Store.load(dbPath: path);
    expect(second.chats.map((c) => c.persona.name), ['first', 'second']);
    for (final chat in second.chats) {
      final name = chat.persona.name;
      expect(
          chat.msgs.map((m) => m.text), List.generate(530, (i) => '$name/$i'));
      second.addOut(chat, text: 'tail');
    }
    await second.shutdownForReplace();
    final third = await Store.load(dbPath: path);
    for (final chat in third.chats) {
      expect(chat.msgs.length, 531);
      expect(chat.msgs.last.text, 'tail');
    }
    await third.shutdownForReplace();
  });
}

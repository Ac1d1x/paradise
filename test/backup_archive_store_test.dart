import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/schema.dart' show TtsEngine;
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/backup/backup_module.dart';
import 'package:paradise/data/human/sticker_lib.dart';
import 'package:paradise/data/mcp/mcp_client.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/recall/recall_settings.dart';
import 'package:paradise/data/speech_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/world_book/world_book.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_paths.dart';

/// End to end over the unified v2 archive: referenced asset files ride in the
/// zip, paths are rewritten on export and restored on import, and world books,
/// skills, tasks, stickers and optional API keys survive the trip.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory device;

  setUp(() async {
    device = await Directory.systemTemp.createTemp('backup_archive_store');
    PathProviderPlatform.instance = FakePathProvider(device.path);
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({'chats': '[]'});
  });

  tearDown(() async {
    try {
      await device.delete(recursive: true);
    } catch (_) {}
  });

  Future<Store> boot(String name, String docsName) async {
    final s = await Store.load(dbPath: p.join(device.path, '$name.db'));
    addTearDown(s.shutdownForReplace);
    s.debugBackupDocsDir = Directory(p.join(device.path, docsName));
    await s.debugBackupDocsDir!.create(recursive: true);
    return s;
  }

  Future<String> putFile(Directory docs, String name, List<int> bytes) async {
    final f = File(p.join(docs.path, name));
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  test('Recall settings survive restart, ZIP merge and overwrite', () async {
    const settings = RecallSettings(
      enabled: false,
      defaultAccess: MemoryAccess.readGlobal,
      topK: 6,
      budgetChars: 2400,
      minScore: 1.5,
      triggerBoost: 4,
      minQueryChars: 0,
      absorbWorldLore: false,
      autoDistillOnCompact: false,
      distillBatchLimit: 70,
      roleAtomCap: 300,
      globalAtomCap: 500,
    );
    final source = await boot('source', 'source');
    source.setRecallSettings(settings);
    final restarted = await boot('restart', 'restart');
    expect(restarted.recallSettings.toJson(), settings.toJson());
    expect(restarted.loadReliable, isTrue);
    final bytes = await restarted.exportBackupArchive();
    SharedPreferences.setMockInitialValues({'chats': '[]'});
    final target = await boot('target', 'target');
    expect(target.recallSettings.enabled, isTrue);
    await target.importBackupArchive(bytes, overwrite: false);
    expect(target.recallSettings.toJson(), settings.toJson());
    target.setRecallSettings(const RecallSettings(topK: 2));
    await target.importBackupArchive(bytes, overwrite: false);
    expect(target.recallSettings.topK, 2);
    await target.importBackupArchive(bytes, overwrite: true);
    expect(target.recallSettings.toJson(), settings.toJson());
    final restored = await boot('restored', 'restored');
    expect(restored.recallSettings.toJson(), settings.toJson());
  });

  test('export packs assets, world books & skills; default excludes API keys',
      () async {
    final a = await boot('a', 'docsA');
    final docsA = a.debugBackupDocsDir!;

    final avatarPath = await putFile(docsA, 'her.png', [10, 20, 30]);
    final wallPath = await putFile(docsA, 'wall.png', [40, 50]);
    final picPath = await putFile(docsA, 'pic.jpg', [60, 70, 80]);
    final stickerPath = await putFile(docsA, 'meme.png', [90]);
    final thumbPath = await putFile(docsA, 'meme_thumb.png', [91]);

    final chat = Chat(
      id: 'c1',
      persona:
          Persona(name: 'Her', prompt: 'x', color: 0, avatarPath: avatarPath),
    );
    chat.msgs.add(Msg(
        id: 'm1',
        out: true,
        text: picPath,
        time: 1,
        kind: MsgKind.photo,
        data: {'path': picPath, 'name': 'pic.jpg'}));
    chat.msgs.add(Msg(
        id: 'm2',
        out: true,
        text: '',
        time: 2,
        kind: MsgKind.gift,
        data: {'item': 'energy', 'title': '能量饮料', 'effect': '+30'}));
    a.chats.add(chat);
    a.chatsChanged();
    a.setWallpaper(wallPath);
    a.human!.stickers.add(
        kind: StickerKind.image,
        value: stickerPath,
        name: 'meme',
        thumb: thumbPath);
    a.human!.scheduler
        .schedule(chatId: 'c1', delayMs: 60000, prompt: 'check in');
    await a.worldBooks.setBudget(8);
    await a.worldBooks.create(
      name: 'Avalon',
      entries: [
        WorldEntry(id: 'we1', keys: ['castle'], content: 'Ancient keep'),
      ],
    );
    await a.skills.importFromText(
      '---\nname: Greeting Helper\ndescription: Helps greet\n---\nSay hello warmly.',
    );
    a.tools.upsertServer(McpServerConfig(
        id: 's1', name: 'source MCP', url: 'https://mcp.example'));
    a.speechConfig
      ..setAutoSpeak(AutoSpeak.voiceOnly)
      ..setVoiceBubbles(false)
      ..setEngine(TtsEngine.api)
      ..setBaseUrl('https://voice.example.com/v1')
      ..setApiKey('source speech key')
      ..setVoice('coral')
      ..setSpeed(1.4);
    final ai = await AiConfig.load();
    ai.saveApiKey(ai.settings.providers.first.id, 'source provider key');
    a.attachAi(ai);

    final bytes = await a.exportBackupArchive();
    expect(looksLikeZip(bytes), isTrue);

    final parsed = parseJsonBackupArchive(bytes);
    expect(parsed.missing, isEmpty, reason: 'every referenced file exists');
    expect(parsed.assets.length, 5,
        reason: 'avatar, wallpaper, photo, sticker, thumb');
    final chatDoc = parsed.document.chats.single;
    expect((chatDoc['persona'] as Map)['avatarPath'], startsWith('files/'));
    final firstMsgData =
        ((chatDoc['msgs'] as List).first as Map)['data'] as Map;
    expect(firstMsgData['path'], startsWith('files/'));
    expect(parsed.document.settings['wallpaperPath'], startsWith('files/'));
    expect(parsed.document.speech!['baseUrl'], 'https://voice.example.com/v1');
    expect(parsed.document.speech!.containsKey('apiKey'), isFalse);
    expect(parsed.document.secretPool, isNull,
        reason: 'default export excludes API keys');
    expect(parsed.document.human!.containsKey('mcp'), isFalse);
    expect(parsed.document.worldBooks!['budgetK'], 8);
    expect(parsed.document.skills, hasLength(1));
    expect(chat.msgs.first.data['path'], picPath,
        reason: 'export must not rewrite the live Store');

    // A fresh device: new database, new docs dir, wiped prefs.
    final deviceB = await Directory.systemTemp.createTemp('backup_device_b');
    addTearDown(() async {
      try {
        await deviceB.delete(recursive: true);
      } catch (_) {}
    });
    PathProviderPlatform.instance = FakePathProvider(deviceB.path);
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({'chats': '[]'});
    final b = await boot('b', 'docsB');
    final bAi = await AiConfig.load();
    b.attachAi(bAi);
    b.tools.upsertServer(McpServerConfig(
        id: 'local', name: 'local MCP', url: 'https://local.mcp'));
    b.speechConfig.setApiKey('local speech key');
    final report = await b.importBackupArchive(bytes, overwrite: true);
    expect(report.warnings, isEmpty);
    expect(report.chats, 1);
    expect(report.files, 5);
    expect(report.worldBooks, 1);
    expect(report.skills, 1);
    expect(report.secrets, 0);

    final rc = b.chats.singleWhere((c) => c.id == 'c1');
    expect(rc.msgs.where((m) => m.kind == MsgKind.gift), hasLength(1));
    final photo = rc.msgs.firstWhere((m) => m.kind == MsgKind.photo);
    expect(photo.text, picPath,
        reason: 'only attachment fields may be rewritten');
    final restoredPic = photo.data['path'] as String;
    expect(restoredPic, startsWith(p.join(device.path, 'docsB')));
    expect(await File(restoredPic).readAsBytes(), [60, 70, 80]);
    expect(await File(rc.persona.avatarPath).readAsBytes(), [10, 20, 30]);
    expect(b.wallpaperPath, startsWith(p.join(device.path, 'docsB')));
    expect(b.human!.stickers.items.any((s) => s.name == 'meme'), isTrue);
    final restoredSticker =
        b.human!.stickers.items.firstWhere((s) => s.name == 'meme');
    expect(await File(restoredSticker.value).exists(), isTrue);
    expect(b.human!.scheduler.tasks, hasLength(1));
    expect(b.worldBooks.books.single.name, 'Avalon');
    expect(b.worldBooks.budgetK, 8);
    expect(b.skills.skills.single.name, 'Greeting Helper');
    expect(await b.skills.readSkill(b.skills.skills.single.id),
        contains('Say hello warmly.'));
    expect(b.tools.mcpServers.single.name, 'local MCP');
    expect(b.speechConfig.autoSpeak, AutoSpeak.voiceOnly);
    expect(b.speechConfig.voiceBubbles, isFalse);
    expect(b.speechConfig.engine, TtsEngine.api);
    expect(b.speechConfig.voice, 'coral');
    expect(b.speechConfig.speed, 1.4);
    expect(b.speechConfig.apiKey, 'local speech key');
    expect(bAi.hasAnyKey(), isFalse);
  });

  test('missing files are warnings, not failures', () async {
    final a = await boot('a', 'docsA');
    a.chats.add(Chat(
        id: 'c1',
        persona: Persona(
            name: 'Her',
            prompt: 'x',
            color: 0,
            avatarPath: '/gone/avatar.png')));
    a.chatsChanged();
    final bytes = await a.exportBackupArchive();
    final parsed = parseJsonBackupArchive(bytes);
    expect(parsed.missing, ['/gone/avatar.png']);

    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({'chats': '[]'});
    final b = await boot('b', 'docsB');
    final report = await b.importBackupArchive(bytes, overwrite: true);
    expect(report.chats, 1);
    expect(report.warnings.any((w) => w.contains('/gone/avatar.png')), isTrue);
    expect(b.chats.single.persona.avatarPath, '/gone/avatar.png');
  });
}

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/schema.dart' show Provider;
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/backup/backup_module.dart';
import 'package:paradise/data/mcp/mcp_client.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Export then import over unified v2 ZIP archives, against a real Store.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final opened = <Store>[];

  Future<void> closeOpened() async {
    for (final s in opened.reversed) {
      try {
        await s.shutdownForReplace();
      } catch (_) {}
    }
    opened.clear();
  }

  tearDown(closeOpened);

  Future<(Store, AiConfig)> boot(
      [Map<String, Object> prefs = const {'chats': '[]'}]) async {
    await closeOpened();
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues(Map<String, Object>.from(prefs));
    final store = await Store.load();
    opened.add(store);
    final ai = await AiConfig.load();
    store.attachAi(ai);
    return (store, ai);
  }

  void seedDefaultProviders(AiConfig ai) {
    for (final id in ['openai', 'anthropic']) {
      if (ai.providerOf(id) == null) {
        ai.addProvider(
            Provider(id: id, name: id, baseUrl: 'https://api.$id.test/v1'));
      }
    }
  }

  test('shutdown drains cleanup after failure and releases the lease once', () async {
    final (s, _) = await boot();
    final chat = s.createChat('A','B');
    var releases = 0;
    s.closeTerminals = (_) async => throw StateError('close failed');
    s.releaseWriter = () async { releases++; };
    final closing = s.shutdownForReplace();
    s.send(chat, 'late');
    expect(s.shutdownForReplace(),same(closing));
    await expectLater(closing,throwsStateError);
    expect(chat.msgs,isEmpty);
    expect(releases,1);
  });

  test('broken preferences isolate each domain and disable auto backup', () async {
    final (s, _) = await boot({
      'human.settings.v2': '{',
      'h_stickers': '[{"id":"s1","kind":"emoji","value":"🙂"}]',
      'dark': 'bad', 'textSize': 21.0,
    });
    expect(s.human!.loadReliable, isFalse);
    expect(s.human!.stickers.items.single.id, 's1');
    expect(s.textSize, 21);
    expect(s.loadReliable, isFalse);
  });

  test('a chat survives a round trip with its messages', () async {
    final (s, _) = await boot();
    final c = s.createChat('Her', 'a persona', bio: 'hello');
    c.msgs.add(Msg(id: 'm1', out: false, text: 'first', time: 1));
    c.msgs.add(Msg(id: 'm2', out: true, text: 'second', time: 2));
    c.ws..workspaceId='orphan'..allowAll=true;
    c.pinned = true;
    c.draft = 'unsent';

    final bytes = await s.exportBackupArchive();

    final (fresh, _) =
        await boot({'dark': true, 'textSize': 22.0, 'chats': '[]'});
    expect(fresh.chats, isEmpty);

    final report = await fresh.importBackupArchive(bytes, overwrite: true);
    expect(report.chats, 1);
    expect(report.messages, 2);
    expect(fresh.chats.single.persona.name, 'Her');
    expect(fresh.chats.single.persona.bio, 'hello');
    expect(fresh.chats.single.msgs.map((m) => m.text), ['first', 'second']);
    expect(fresh.chats.single.pinned, isTrue);
    expect(fresh.chats.single.ws.isBound, isFalse);
    expect(fresh.chats.single.draft, 'unsent');
  });

  for (final overwrite in [false, true]) {
    test(
        'imported personas survive reloading the store (overwrite: $overwrite)',
        () async {
      final (source, _) = await boot();
      final shared =
          source.createPersonaCard(name: 'Ada', description: 'From backup');
      final added =
          source.createPersonaCard(name: 'Grace', description: 'New card');
      final bytes = await source.exportBackupArchive();

      final local = shared.copyWith(description: 'Local edit');
      final (target, _) = await boot({
        'chats': '[]',
        'userPersonas': jsonEncode([local.toJson()]),
      });
      final report =
          await target.importBackupArchive(bytes, overwrite: overwrite);
      expect(report.personas, overwrite ? 2 : 1);

      SharedPreferences.resetStatic();
      final restored = await Store.load();
      expect(restored.personas.map((card) => card.toJson()), [
        (overwrite ? shared : local).toJson(),
        added.toJson(),
      ]);
    });
  }

  test(
      'current, default, character and chat persona locks survive a round trip',
      () async {
    final (source, _) = await boot();
    final one = source.createPersonaCard(name: 'One');
    final two = source.createPersonaCard(name: 'Two');
    source.selectPersona(two.id);
    source.toggleDefaultPersona(one.id);
    source.toggleCharLock('Ada', two.id);
    source.toggleChatLock(source.createChat('Ada', ''), one.id);
    final bytes = await source.exportBackupArchive();
    final (target, _) = await boot();
    await target.importBackupArchive(bytes, overwrite: true);
    final restored = await Store.load();
    expect(restored.activePersona.id, two.id);
    expect(restored.defaultPersona!.id, one.id);
    expect(restored.charLocks['Ada'], [two.id]);
    expect(restored.chats.single.personaId, one.id);
  });

  test('a corrupt persona collection survives ordinary saves', () async {
    const raw = '[{"id":"a","name":"One"}, {"name":"broken"}]';
    final (store, _) = await boot({'userPersonas': raw});
    expect(store.loadReliable, false);
    store.savePersonas();
    expect(store.prefs.getString('userPersonas'), raw);
  });

  test('settings come across, including the wallpaper colour', () async {
    final (s, _) = await boot();
    s.setTextSize(21);
    s.setRadius(24);
    s.setHaptics(false);
    s.setWallpaper('/docs/wallpapers/1_photo.jpg');
    s.setWallpaperColor(0xFFE91E63);
    s.setWallpaperBubbleGrad(2);
    final bytes = await s.exportBackupArchive();

    final (fresh, _) = await boot();
    expect(fresh.textSize, 16);

    await fresh.importBackupArchive(bytes, overwrite: true);
    expect(fresh.textSize, 21);
    expect(fresh.bubbleRadius, 17);
    expect(fresh.haptics, isFalse);
    expect(fresh.wallpaperPath, '/docs/wallpapers/1_photo.jpg');
    expect(fresh.wallpaperColor, 0xFFE91E63);
    expect(fresh.wallpaperBubbleGrad, 2);
  });

  test('a colour of zero in settings clears rather than setting black',
      () async {
    final (s, _) = await boot();
    final zip = ZipDecoder().decodeBytes(await s.exportBackupArchive());
    final changed = Archive();
    for (final entry in zip.files) {
      if (entry.name == 'settings.json') {
        final m = jsonDecode(utf8.decode(entry.content)) as Map<String, dynamic>;
        m['wallpaperColor'] = 0;
        changed.addFile(
            ArchiveFile.bytes('settings.json', utf8.encode(jsonEncode(m))));
      } else {
        changed.addFile(entry);
      }
    }
    await s.importBackupArchive(ZipEncoder().encodeBytes(changed),
        overwrite: true);
    expect(s.wallpaperColor, isNull);
  });

  test('includeSecrets carries full key pools and restores providers ready',
      () async {
    final (s, ai) = await boot();
    seedDefaultProviders(ai);
    ai.saveApiKey(ai.settings.providers.first.id, 'sk-secret-value-1234');
    ai.addKey('anthropic', label: 'Active', secret: 'anthropic-primary');
    ai.addKey('anthropic',
        label: 'Paused', secret: 'anthropic-secondary', enabled: false);
    s.setSetting(base: 'https://api.example.com/v1');

    final keyless = await s.exportBackupArchive();
    expect(parseJsonBackupArchive(keyless).document.secretPool, isNull);

    final withKeys = await s.exportBackupArchive(includeSecrets: true);
    expect(parseJsonBackupArchive(withKeys).document.secretPool, isNotNull);

    final (fresh, freshAi) = await boot();
    final report = await fresh.importBackupArchive(withKeys, overwrite: true);
    expect(report.ai, isTrue);
    expect(report.secrets, greaterThanOrEqualTo(2));
    expect(freshAi.keyOf(ai.settings.providers.first.id), 'sk-secret-value-1234');
    expect(freshAi.keysOf('anthropic').map((key) => key.label),
        ['Active', 'Paused']);
    expect(freshAi.keysOf('anthropic').last.secret, 'anthropic-secondary');
    expect(freshAi.keysOf('anthropic').last.enabled, isFalse);
    expect(freshAi.settings.providers.map((p) => p.id),
        ai.settings.providers.map((p) => p.id));
    expect(freshAi.settings.pool.length, ai.settings.pool.length);
  });

  test('without overwrite an existing chat is not replaced', () async {
    final (s, _) = await boot();
    final c = s.createChat('Her', 'p');
    c.msgs.add(Msg(id: 'm1', out: false, text: 'original', time: 1));
    final bytes = await s.exportBackupArchive();

    c.msgs.add(Msg(id: 'm2', out: false, text: 'newer', time: 2));
    final report = await s.importBackupArchive(bytes, overwrite: false);

    expect(report.chats, 0);
    expect(report.warnings.single, contains('already here'));
    expect(s.chats.single.msgs.map((m) => m.text), ['original', 'newer']);
  });

  test('a chat that will not parse costs only itself', () async {
    final (s, _) = await boot();
    s
        .createChat('Keep', 'p')
        .msgs
        .add(Msg(id: 'm1', out: false, text: 'safe', time: 1));

    final zip = ZipDecoder().decodeBytes(await s.exportBackupArchive())
      ..addFile(ArchiveFile.bytes(
        'chats/${safeChatFileName('broken')}.json',
        utf8.encode(jsonEncode({
          'id': 'broken',
          'persona': 'not an object',
          'msgs': <dynamic>[],
        })),
      ));

    final (fresh, _) = await boot();
    final report = await fresh.importBackupArchive(
        ZipEncoder().encodeBytes(zip),
        overwrite: true);

    expect(report.chats, 1, reason: 'the good conversation still arrived');
    expect(report.warnings.single, contains('broken'));
    expect(fresh.chats.single.persona.name, 'Keep');
    expect(fresh.chats.single.msgs.single.text, 'safe');
  });

  test('a restored chat is wired to the store so later edits are saved',
      () async {
    final (s, _) = await boot();
    s.createChat('Her', 'p');
    final bytes = await s.exportBackupArchive();

    final (fresh, _) = await boot();
    await fresh.importBackupArchive(bytes, overwrite: true);

    final restored = fresh.chats.single;
    restored.msgs
        .add(Msg(id: 'm9', out: false, text: 'after restore', time: 9));

    await fresh.flush();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('chats') ?? '';
    expect(raw, contains('after restore'));
  });

  test('a merge keeps local config, providers, pool, keys and world books',
      () async {
    final (source, sourceAi) = await boot();
    seedDefaultProviders(sourceAi);
    sourceAi.saveApiKey('openai', 'sk-source');
    sourceAi.addPoolEntry('openai', 'gpt-source');
    sourceAi.addProvider(Provider(
        id: 'custom', name: 'Custom', baseUrl: 'https://custom.example/v1'));
    sourceAi.saveApiKey('custom', 'sk-custom');
    source.setTextSize(22);
    source.setLocale('en');
    source.human!.settings.quiet = false;
    source.human!.scheduler
        .schedule(chatId: 'c', delayMs: 60000, prompt: 'source task', now: 1000);
    await source.worldBooks.create(name: 'Source World');
    source.createPersonaCard(name: 'Source Card');
    source.createChat('Source Chat', 'p');
    source.human!.changed();
    final bytes = await source.exportBackupArchive(includeSecrets: true);

    final (local, localAi) = await boot();
    seedDefaultProviders(localAi);
    localAi.saveApiKey('openai', 'sk-local');
    localAi.addPoolEntry('openai', 'gpt-local');
    localAi.patchProvider(
        'openai', (p) => p.copyWith(baseUrl: 'https://local.example/v1'));
    localAi.addProvider(Provider(
        id: 'local_only',
        name: 'Local Only',
        baseUrl: 'https://local.example/v1'));
    localAi.saveApiKey('local_only', 'sk-local-only');
    local.setTextSize(18);
    local.setLocale('zh');
    local.setDark(false);
    local.human!.settings.quiet = true;
    local.tools.upsertServer(McpServerConfig(
        id: 'local', name: 'local mcp', url: 'https://local.mcp'));
    await local.worldBooks.create(name: 'Local World');
    local.human!.scheduler
        .schedule(chatId: 'c', delayMs: 60000, prompt: 'local task', now: 2000);
    local.human!.changed();

    final report = await local.importBackupArchive(bytes, overwrite: false);
    expect(report.chats, 1);
    expect(report.personas, 1);
    expect(report.worldBooks, 1);
    expect(report.tasks, 1);
    expect(report.ai, isTrue);
    expect(report.secrets, 1,
        reason: 'only the provider the backup added needs a key');

    expect(local.textSize, 18);
    expect(local.localeTag, 'zh');
    expect(local.human!.settings.quiet, isTrue);
    expect(local.tools.mcpServers.single.name, 'local mcp');
    expect(local.worldBooks.books.map((b) => b.name),
        containsAll(['Local World', 'Source World']));

    final openai = localAi.providerOf('openai')!;
    expect(openai.baseUrl, 'https://local.example/v1');
    expect(localAi.keyOf('openai'), 'sk-local');
    expect(localAi.settings.pool.map((node) => node.modelId), ['gpt-local']);
    expect(localAi.providerOf('local_only'), isNotNull);
    expect(localAi.keyOf('local_only'), 'sk-local-only');
    expect(localAi.providerOf('custom'), isNotNull);
    expect(localAi.keyOf('custom'), 'sk-custom');
    expect(local.human!.scheduler.tasks.map((t) => t.prompt),
        containsAll(['local task', 'source task']));

    // Re-importing the exact same archive in merge mode is idempotent.
    final providers = localAi.settings.providers.length;
    final nodes = localAi.settings.pool.length;
    final keys = localAi.keysOf('openai').length;
    final tasks = local.human!.scheduler.tasks.length;
    final books = local.worldBooks.books.length;
    final second = await local.importBackupArchive(bytes, overwrite: false);
    expect(second.chats, 0);
    expect(second.personas, 0);
    expect(second.worldBooks, 0);
    expect(second.human, isFalse);
    expect(second.tasks, 0);
    expect(second.settings, 0);
    expect(second.ai, isFalse);
    expect(second.secrets, 0);
    expect(localAi.settings.providers.length, providers);
    expect(localAi.settings.pool.length, nodes);
    expect(localAi.keysOf('openai').length, keys);
    expect(local.human!.scheduler.tasks.length, tasks);
    expect(local.worldBooks.books.length, books);
  });

  test('an explicit overwrite replaces the local configuration', () async {
    final (source, sourceAi) = await boot();
    seedDefaultProviders(sourceAi);
    sourceAi.saveApiKey('openai', 'sk-source');
    sourceAi.addPoolEntry('openai', 'gpt-source');
    source.setTextSize(22);
    source.setLocale('en');
    source.human!.settings.quiet = false;
    await source.worldBooks.create(name: 'Source World');
    source.human!.scheduler
        .schedule(chatId: 'c', delayMs: 60000, prompt: 'source task', now: 1000);
    source.human!.changed();
    final bytes = await source.exportBackupArchive(includeSecrets: true);

    final (local, localAi) = await boot();
    seedDefaultProviders(localAi);
    localAi.saveApiKey('openai', 'sk-local');
    localAi.addPoolEntry('openai', 'gpt-local');
    localAi.addProvider(Provider(
        id: 'local_only',
        name: 'Local Only',
        baseUrl: 'https://local.example/v1'));
    localAi.saveApiKey('local_only', 'sk-local-only');
    local.setTextSize(18);
    local.setLocale('zh');
    local.human!.settings.quiet = true;
    local.tools.upsertServer(McpServerConfig(
        id: 'local', name: 'local mcp', url: 'https://local.mcp'));
    await local.worldBooks.create(name: 'Local World');
    local.human!.scheduler
        .schedule(chatId: 'c', delayMs: 60000, prompt: 'local task', now: 2000);
    local.human!.changed();

    await local.importBackupArchive(bytes, overwrite: true);

    expect(localAi.keyOf('openai'), 'sk-source');
    expect(localAi.providerOf('openai')!.baseUrl,
        sourceAi.providerOf('openai')!.baseUrl);
    expect(localAi.settings.pool.map((n) => n.modelId),
        sourceAi.settings.pool.map((n) => n.modelId));
    expect(localAi.providerOf('local_only'), isNull);
    expect(localAi.keysOf('local_only'), isEmpty);
    expect(local.textSize, 22);
    expect(local.localeTag, 'en');
    expect(local.human!.settings.quiet, isFalse);
    expect(local.worldBooks.books.map((b) => b.name), ['Source World']);
    expect(local.tools.mcpServers.single.name, 'local mcp',
        reason: 'MCP credentials never come from a file');
    expect(local.human!.scheduler.tasks.map((t) => t.prompt), ['source task']);
  });

  test('a merge on a blank install still restores the whole account', () async {
    final (source, sourceAi) = await boot();
    seedDefaultProviders(sourceAi);
    final sourceChat = source.createChat('Her', 'p');
    sourceChat.msgs.add(Msg(id: 'm1', out: false, text: 'hello', time: 1));
    source.createPersonaCard(name: 'Ada', description: 'from backup');
    sourceAi.saveApiKey('openai', 'sk-source');
    sourceAi.addPoolEntry('openai', 'gpt-source');
    sourceAi.addProvider(Provider(
        id: 'custom', name: 'Custom', baseUrl: 'https://custom.example/v1'));
    sourceAi.saveApiKey('custom', 'sk-custom');
    source.setTextSize(21);
    source.setDark(true);
    await source.worldBooks.create(name: 'Mythos');
    source.human!.scheduler.schedule(
        chatId: sourceChat.id,
        delayMs: 60000,
        prompt: 'source task',
        now: 1000);
    source.human!.settings.quiet = false;
    source.human!.changed();
    final bytes = await source.exportBackupArchive(includeSecrets: true);

    final (blank, blankAi) = await boot();
    final report = await blank.importBackupArchive(bytes, overwrite: false);
    expect(report.chats, 1);
    expect(report.worldBooks, 1);
    expect(blank.chats.single.msgs.single.text, 'hello');
    expect(blank.personas.single.name, 'Ada');
    expect(blankAi.keyOf('openai'), 'sk-source');
    expect(blankAi.keyOf('custom'), 'sk-custom');
    expect(blankAi.settings.pool.any((n) => n.modelId == 'gpt-source'), isTrue);
    expect(blank.textSize, 21);
    expect(blank.dark, isTrue);
    expect(blank.worldBooks.books.single.name, 'Mythos');
    expect(blank.human!.scheduler.tasks.any((t) => t.prompt == 'source task'),
        isTrue);
    expect(blank.human!.settings.quiet, isFalse);
  });
}

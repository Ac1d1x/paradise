import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/schema.dart' show Provider;
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/mcp/mcp_client.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Export then import, against a real store.
///
/// The format itself is covered in backup_test.dart. This is the half that can
/// only go wrong against a store: whether a restored chat is actually wired to
/// the store's change listener, and whether the provider keys the document
/// carries by design (backup.dart: a restore that leaves every provider
/// unconfigured is no backup) come back configured.
void main() {
  // Store.load drives the theme controller, which schedules a frame
  TestWidgetsFlutterBinding.ensureInitialized();

  /// A blank store.
  ///
  /// The default is not an empty set of chats: with no chats preference at all
  /// the store seeds its starter conversations, which is right for a real first
  /// launch and wrong for a test that wants nothing in the way. An explicit
  /// empty list is what a user who deleted everything would actually have.
  Future<(Store, AiConfig)> boot(
      [Map<String, Object> prefs = const {'chats': '[]'}]) async {
    // Two things stand between a clean boot and a stale one. The store saves on
    // a debounce, so a store built a moment ago can still have a save in flight
    // that would land in the next mock. And getInstance hands back the same
    // cached instance for the life of the test, so setMockInitialValues on its
    // own changes nothing once anything has read a preference.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues(Map<String, Object>.from(prefs));
    final store = await Store.load();
    final ai = await AiConfig.load();
    store.attachAi(ai);
    return (store, ai);
  }

  void seedDefaultProviders(AiConfig ai) {
    for (final id in ['openai', 'anthropic']) {
      if (ai.providerOf(id) == null) {
        ai.addProvider(Provider(id: id, name: id, baseUrl: 'https://api.$id.test/v1'));
      }
    }
  }

  Future<void> legacyWallet(Map<String, dynamic> wallet) async {
    await (await SharedPreferences.getInstance())
        .setString('h_wallet', jsonEncode(wallet));
  }

  Future<Map<String, dynamic>?> legacyWalletOf() async {
    final raw = (await SharedPreferences.getInstance()).getString('h_wallet');
    if (raw == null) return null;
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  test('a chat survives a round trip with its messages', () async {
    final (s, _) = await boot();
    final c = s.createChat('Her', 'a persona', bio: 'hello');
    c.msgs.add(Msg(id: 'm1', out: false, text: 'first', time: 1));
    c.msgs.add(Msg(id: 'm2', out: true, text: 'second', time: 2));
    c.pinned = true;
    c.draft = 'unsent';

    final raw = s.exportBackupString();

    // a second install, nothing carried over
    final (fresh, _) =
        await boot({'dark': true, 'textSize': 22.0, 'chats': '[]'});
    expect(fresh.chats, isEmpty);

    final report = fresh.importBackupString(raw, overwrite: true);
    expect(report.chats, 1);
    expect(report.messages, 2);
    expect(fresh.chats.single.persona.name, 'Her');
    expect(fresh.chats.single.persona.bio, 'hello');
    expect(fresh.chats.single.msgs.map((m) => m.text), ['first', 'second']);
    expect(fresh.chats.single.pinned, isTrue);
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
      final raw = source.exportBackupString();

      final local = shared.copyWith(description: 'Local edit');
      final (target, _) = await boot({
        'chats': '[]',
        'userPersonas': jsonEncode([local.toJson()]),
      });
      final report = target.importBackupString(raw, overwrite: overwrite);
      expect(report.personas, overwrite ? 2 : 1);

      SharedPreferences.resetStatic();
      final restored = await Store.load();
      expect(restored.personas.map((card) => card.toJson()), [
        (overwrite ? shared : local).toJson(),
        added.toJson(),
      ]);
    });
  }

  test('settings come across, including the wallpaper colour', () async {
    final (s, _) = await boot();
    s.setTextSize(21);
    s.setRadius(24);
    s.setHaptics(false);
    s.setWallpaper('/docs/wallpapers/1_photo.jpg');
    s.setWallpaperColor(0xFFE91E63);
    s.setWallpaperBubbleGrad(2);
    final raw = s.exportBackupString();

    final (fresh, _) = await boot();
    expect(fresh.textSize, 16,
        reason: 'a fresh install is at its own defaults');

    fresh.importBackupString(raw, overwrite: true);
    expect(fresh.textSize, 21);
    expect(fresh.bubbleRadius, 24);
    expect(fresh.haptics, isFalse);
    expect(fresh.wallpaperPath, '/docs/wallpapers/1_photo.jpg');
    expect(fresh.wallpaperColor, 0xFFE91E63);
    expect(fresh.wallpaperBubbleGrad, 2);
  });

  test('a colour of zero in the file clears rather than setting black',
      () async {
    // the store treats 0 as absent on the way in, so a file written by a build
    // that stored it that way must not turn the accent black
    final (s, _) = await boot();
    final raw = s.exportBackupString()
        .replaceFirst('"wallpaperColor": null', '"wallpaperColor": 0');
    s.importBackupString(raw, overwrite: true);
    expect(s.wallpaperColor, isNull);
  });

  test('the document carries the provider keys and a restore stays configured',
      () async {
    // The user's own backup is handed to the system save dialog, so the keys
    // travel: backup.dart documents the trade ("a backup whose restore
    // leaves every provider unconfigured is no backup"). What must never
    // travel is the v2 archive built for the remote targets, which strips
    // them and is what _uploadRemote sends.
    final (s, ai) = await boot();
    seedDefaultProviders(ai);
    ai.saveApiKey(ai.settings.providers.first.id, 'sk-secret-value-1234');
    ai.addKey('anthropic', label: 'Active', secret: 'anthropic-primary');
    ai.addKey('anthropic', label: 'Paused', secret: 'anthropic-secondary', enabled: false);
    s.setSetting(base: 'https://api.example.com/v1');

    final raw = s.exportBackupString();
    expect(raw, contains('secrets'));

    // a second install, nothing carried over
    final (fresh, freshAi) = await boot();
    final report = fresh.importBackupString(raw, overwrite: true);
    expect(report.ai, isTrue);
    expect(freshAi.keyOf(ai.settings.providers.first.id), 'sk-secret-value-1234',
        reason: 'the whole point of the secrets section');
    expect(freshAi.keysOf('anthropic').map((key) => key.label), ['Active', 'Paused']);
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
    final raw = s.exportBackupString();

    // the same conversation has moved on since the backup was taken
    c.msgs.add(Msg(id: 'm2', out: false, text: 'newer', time: 2));
    final report = s.importBackupString(raw, overwrite: false);

    expect(report.chats, 0);
    expect(report.warnings.single, contains('already here'));
    expect(s.chats.single.msgs.map((m) => m.text), ['original', 'newer']);
  });

  test('a chat that will not parse costs only itself', () async {
    // the loader this replaces wrapped the whole list in one try and cleared it,
    // so one bad record used to cost every conversation in the file
    final (s, _) = await boot();
    s
        .createChat('Keep', 'p')
        .msgs
        .add(Msg(id: 'm1', out: false, text: 'safe', time: 1));

    // valid json throughout, and a persona that is a string where an object
    // belongs, so the record only fails when it is turned back into a Chat
    final doc =
        jsonDecode(s.exportBackupString()) as Map<String, dynamic>;
    final sections = doc['sections'] as Map<String, dynamic>;
    sections['chats'] = [
      ...(sections['chats'] as List),
      {'id': 'broken', 'persona': 'not an object', 'msgs': <dynamic>[]},
    ];

    final (fresh, _) = await boot();
    final report =
        fresh.importBackupString(jsonEncode(doc), overwrite: true);

    expect(report.chats, 1, reason: 'the good conversation still arrived');
    expect(report.warnings.single, contains('broken'));
    expect(fresh.chats.single.persona.name, 'Keep');
    expect(fresh.chats.single.msgs.single.text, 'safe');
  });

  test('a restored chat is wired to the store so later edits are saved',
      () async {
    // a chat without the store's change listener changes on screen and never
    // reaches storage, which is exactly what createChat guards against
    final (s, _) = await boot();
    s.createChat('Her', 'p');
    final (fresh, _) = await boot();
    fresh.importBackupString(s.exportBackupString(),
        overwrite: true);

    final restored = fresh.chats.single;
    restored.msgs
        .add(Msg(id: 'm9', out: false, text: 'after restore', time: 9));

    // the store persists through the debounce
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('chats') ?? '';
    expect(raw, contains('after restore'));
  });

  test('the legacy wallet blob and the assistant settings ride along', () async {
    final (s, _) = await boot();
    await legacyWallet({'balance': 4321, 'txs': <Object>[]});
    s.human!.settings.enabled = false;
    s.human!.changed();
    final raw = s.exportBackupString();

    final (fresh, _) = await boot();
    expect(await legacyWalletOf(), isNull,
        reason: 'a fresh install has no retired ledger');

    final report = fresh.importBackupString(raw, overwrite: true);
    expect(report.wallet, isTrue);
    expect(report.human, isTrue);
    expect((await legacyWalletOf())!['balance'], 4321);
    expect(fresh.human!.settings.enabled, isFalse,
        reason: 'the assistant settings came back too');
  });

  test('a merge keeps local config, providers, chain, keys and balance', () async {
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
    await legacyWallet({
      'balance': 4321,
      'txs': [
        {'id': 'source-tx', 'title': 'source tx', 'amount': 12.5}
      ]
    });
    source.human!.scheduler
        .schedule(chatId: 'c', delayMs: 60000, prompt: 'source task', now: 1000);
    source.createPersonaCard(name: 'Source Card');
    source.createChat('Source Chat', 'p');
    source.human!.changed();
    final raw = source.exportBackupString();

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
    await legacyWallet({
      'balance': 500,
      'txs': [
        {'id': 'local-tx', 'title': 'local tx', 'amount': 5}
      ]
    });
    local.human!.scheduler
        .schedule(chatId: 'c', delayMs: 60000, prompt: 'local task', now: 2000);
    local.human!.changed();

    final report = local.importBackupString(raw, overwrite: false);
    expect(report.chats, 1);
    expect(report.personas, 1);
    expect(report.wallet, isTrue);
    expect(report.tasks, 1);
    expect(report.ai, isTrue);
    expect(report.secrets, 1,
        reason: 'only the provider the backup added needs a key');

    expect(local.textSize, 18);
    expect(local.localeTag, 'zh');
    expect(local.human!.settings.quiet, isTrue);
    expect(local.tools.mcpServers.single.name, 'local mcp');

    final openai = localAi.providerOf('openai')!;
    expect(openai.baseUrl, 'https://local.example/v1');
    expect(localAi.keyOf('openai'), 'sk-local');
    expect(localAi.settings.pool.map((node) => node.modelId), ['gpt-local'],
        reason: 'a merge does not change the active fallback chain');
    expect(localAi.providerOf('local_only'), isNotNull,
        reason: 'a local provider is never removed by a merge');
    expect(localAi.keyOf('local_only'), 'sk-local-only');
    expect(localAi.providerOf('custom'), isNotNull);
    expect(localAi.keyOf('custom'), 'sk-custom');

    final merged = (await legacyWalletOf())!;
    expect(merged['balance'], 500, reason: 'the local balance wins');
    expect(
        (merged['txs'] as List).map((t) => (t as Map)['title']),
        containsAll(['local tx', 'source tx']));
    expect(local.human!.scheduler.tasks.map((t) => t.prompt),
        containsAll(['local task', 'source task']));

    final providers = localAi.settings.providers.length;
    final nodes = localAi.settings.pool.length;
    final keys = localAi.keysOf('openai').length;
    final txs = (merged['txs'] as List).length;
    final tasks = local.human!.scheduler.tasks.length;
    final second = local.importBackupString(raw, overwrite: false);
    expect(second.chats, 0);
    expect(second.personas, 0);
    expect(second.wallet, isFalse);
    expect(second.human, isFalse);
    expect(second.tasks, 0);
    expect(second.settings, 0);
    expect(second.ai, isFalse);
    expect(second.secrets, 0);
    expect(localAi.settings.providers.length, providers);
    expect(localAi.settings.pool.length, nodes);
    expect(localAi.keysOf('openai').length, keys);
    expect((await legacyWalletOf())!['txs'], hasLength(txs));
    expect(local.human!.scheduler.tasks.length, tasks);
  });

  test('an explicit overwrite replaces the local configuration', () async {
    final (source, sourceAi) = await boot();
    seedDefaultProviders(sourceAi);
    sourceAi.saveApiKey('openai', 'sk-source');
    sourceAi.addPoolEntry('openai', 'gpt-source');
    source.setTextSize(22);
    source.setLocale('en');
    source.human!.settings.quiet = false;
    await legacyWallet({
      'balance': 4321,
      'txs': [
        {'id': 'source-tx', 'title': 'source tx', 'amount': 12.5}
      ]
    });
    source.human!.scheduler
        .schedule(chatId: 'c', delayMs: 60000, prompt: 'source task', now: 1000);
    source.human!.changed();
    final raw = source.exportBackupString();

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
    await legacyWallet({
      'balance': 500,
      'txs': [
        {'id': 'local-tx', 'title': 'local tx', 'amount': 5}
      ]
    });
    local.human!.scheduler
        .schedule(chatId: 'c', delayMs: 60000, prompt: 'local task', now: 2000);
    local.human!.changed();

    local.importBackupString(raw, overwrite: true);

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
    expect(local.tools.mcpServers.single.name, 'local mcp',
        reason: 'MCP credentials never come from a file');
    final overwritten = (await legacyWalletOf())!;
    expect(overwritten['balance'], 4321);
    expect(
        (overwritten['txs'] as List).map((t) => (t as Map)['title']),
        ['source tx']);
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
    await legacyWallet({
      'balance': 4321,
      'txs': [
        {'id': 'source-tx', 'title': 'source tx', 'amount': 10}
      ]
    });
    source.human!.scheduler
        .schedule(chatId: sourceChat.id, delayMs: 60000, prompt: 'source task', now: 1000);
    source.human!.settings.quiet = false;
    source.human!.changed();
    final raw = source.exportBackupString();

    final (blank, blankAi) = await boot();
    final report = blank.importBackupString(raw, overwrite: false);
    expect(report.chats, 1);
    expect(blank.chats.single.msgs.single.text, 'hello');
    expect(blank.personas.single.name, 'Ada');
    expect(blankAi.keyOf('openai'), 'sk-source');
    expect(blankAi.keyOf('custom'), 'sk-custom');
    expect(blankAi.settings.pool.any((n) => n.modelId == 'gpt-source'), isTrue);
    expect(blank.textSize, 21);
    expect(blank.dark, isTrue);
    final restoredWallet = (await legacyWalletOf())!;
    expect(restoredWallet['balance'], 4321);
    expect(
        (restoredWallet['txs'] as List)
            .any((t) => (t as Map)['title'] == 'source tx'),
        isTrue);
    expect(blank.human!.scheduler.tasks.any((t) => t.prompt == 'source task'),
        isTrue);
    expect(blank.human!.settings.quiet, isFalse);
  });
}

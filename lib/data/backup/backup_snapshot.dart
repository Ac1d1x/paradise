import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../ai/provider_model.dart' show Provider;
import '../ai/provider_types.dart';
import '../ai_config.dart';
import '../../app_info.dart' show appVersion;
import '../human/hub.dart';
import '../human/human_models.dart';
import '../human/memory.dart';
import '../human/sticker_lib.dart';
import '../models.dart';
import 'auto_backup.dart';
import 'backup.dart';
import 'backup_archive.dart';
import 'backup_host.dart';
import 'backup_remote.dart';
import 'backup_service.dart';

class BackupCoordinator {
  BackupCoordinator(this._host);

  final BackupHost _host;
  late final BackupService _service = BackupService(
    _host.prefs,
    onboarded: () => _host.onboarded,
    loadReliable: () => _host.loadReliable,
    exportArchive: exportBackupArchive,
    notify: () => _host.bump(dataChanged: false),
    sink: MediaStoreBackupSink(),
    fullSink: MediaStoreFullBackupSink(),
  );

  /// Loads policy and target preferences without scheduling a write.
  void load() => _service.load();

  void markDirty() => _service.markDirty();

  Future<void> waitForWrites() => _service.waitForWrites();

  Future<void> tick({DateTime? at, bool force = false}) =>
      _service.tick(at: at, force: force);

  // ---------------------------------------------------------- auto backup

  AutoBackup get autoBackup => _service.autoBackup;
  set autoBackup(AutoBackup policy) => _service.autoBackup = policy;

  /// HumanHub already persists these sections before notifying. A heartbeat
  /// with no actual changes must not make change-mode backups due again.
  void watchHumanForBackup() {
    (Object?, Object?, Object?, Object?, Object?) state() => (
          _host.prefs.get('h_settings'),
          _host.prefs.get('h_stickers'),
          _host.prefs.get('h_memory'),
          _host.prefs.get('h_wallet'),
          _host.prefs.get('h_tasks'),
        );
    var previous = state();
    _host.human?.addListener(() {
      final next = state();
      if (next == previous) return;
      previous = next;
      _service.markDirty();
    });
  }

  /// Persists the policy; turning a mode on kicks an immediate write so the
  /// switch never sits on an empty promise.
  Future<void> setAutoBackup(
      {String? mode,
      int? intervalMin,
      int? windowStart,
      int? windowEnd}) =>
      _service.setAutoBackup(
        mode: mode,
        intervalMin: intervalMin,
        windowStart: windowStart,
        windowEnd: windowEnd,
      );

  /// Forces a write immediately, whatever the schedule says.
  Future<void> backupNow() => _service.backupNow();

  Future<void> debugAutoBackupTick(DateTime now) => _service.tick(at: now);

  /// The backup an onboarding restore can offer. Null when none exists.
  Future<Uint8List?> readAutoBackup() => _service.readAutoBackup();

  /// The full zip backup a reinstall can offer. Null when none exists.
  Future<Uint8List?> readFullBackup() => _service.readFullBackup();

  /// Whether a full zip backup file exists at all, readable or not.
  Future<bool> hasFullBackupFile() => _service.hasFullBackupFile();

  /// Whether a backup file exists at all, even one this fresh install cannot
  /// read directly. Drives the manual-pick offer in onboarding.
  Future<bool> hasAutoBackupFile() => _service.hasAutoBackupFile();

  /// Test seam: point the auto backup at a directory sink so a tick can be
  /// verified end to end without the MediaStore channel.
  set debugBackupSink(BackupSink? sink) => _service.debugBackupSink = sink;

  /// Test seam for the full zip backup, same idea as [debugBackupSink].
  set debugFullBackupSink(FullBackupSink? sink) =>
      _service.debugFullBackupSink = sink;

  // ----------------------------------------------------------------- archive

  /// The archive shared by manual, automatic, WebDAV and S3 exports.
  /// Existing JSON and backup.json ZIP archives remain readable on import.
  Future<Uint8List> exportBackupArchive() {
    final hub = _host.human;
    final document = BackupDoc(
      version: backupArchiveVersion,
      appVersion: appVersion,
      exportedAt: DateTime.now(),
      chats: [for (final chat in _host.chats) chat.toJson()],
      personas: [for (final persona in _host.personas) persona.toJson()],
      settings: exportSettings(),
      ai: _host.ai?.settings.toJson(),
      human: hub?.settings.toJson(),
      tasks: hub?.scheduler.toJson(),
      wallet: _legacyWalletJson(),
      speech: _host.speech?.toJson(),
      stickers: hub == null
          ? null
          : _backupItems('lib3.stickers', hub.stickers.toJson()),
      memory:
          hub == null ? null : _backupItems('lib3.memory', hub.memory.toJson()),
    );
    return compute(_buildStoreBackupArchive, document);
  }

  set debugBackupDocsDir(Directory? dir) => _service.debugBackupDocsDir = dir;

  Directory? get debugBackupDocsDir => _service.debugBackupDocsDir;

  /// Restores an archive, or an old plain-json backup.
  ///
  /// The assets are unpacked into app storage first, then every path in the
  /// document that pointed at one of them is rewritten to its new home before
  /// the document is applied. Doing it in that order is what makes avatars,
  /// stickers and the wallpaper come back on a device that never had the files.
  Future<BackupReport> importBackupArchive(List<int> bytes,
      {required bool overwrite}) async {
    final archive = await compute(parseJsonBackupArchive, bytes);
    final report = BackupReport()
      ..warnings.addAll(archive.warnings)
      ..warnings.addAll(
          archive.missing.map((path) => 'file $path was missing at export'));
    final moved = await _restoreAssets(archive.assets, report);
    final doc = archive.document;
    if (moved.isNotEmpty || doc.version == backupArchiveVersion) {
      final missing = <String>{};
      for (final (:map, :key, :path) in _visitAssetFields(doc)) {
        if (moved[path] case final destination?) {
          map[key] = destination;
        } else if (doc.version == backupArchiveVersion &&
            path.startsWith('files/')) {
          if (missing.add(path))
            report.warnings.add('file $path, missing from the archive');
          map[key] = '';
        }
      }
    }
    return _applyBackupDoc(doc, report, overwrite: overwrite);
  }

  /// Writes every carried file into a fresh directory under app storage and
  /// returns a map from the exporting device's path to the new one.
  Future<Map<String, String>> _restoreAssets(
      Map<String, Uint8List> assets, BackupReport report) async {
    final moved = <String, String>{};
    if (assets.isEmpty) return moved;
    final Directory dir;
    try {
      final base = _service.debugBackupDocsDir ??
          await getApplicationDocumentsDirectory();
      final root = Directory(p.join(base.path, 'restored_assets'));
      if (await FileSystemEntity.type(root.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const FileSystemException('Unsafe restored assets directory.');
      }
      await root.create(recursive: true);
      dir = await root.createTemp('backup-');
    } catch (_) {
      report.warnings.add('the backup files, could not be restored');
      return moved;
    }
    var index = 0;
    for (final entry in assets.entries) {
      try {
        final name = '${index++}_${safeBackupAssetName(entry.key)}';
        final file = File(p.join(dir.path, name));
        await file.writeAsBytes(entry.value, flush: true);
        moved[entry.key] = file.path;
        report.files++;
      } on FileSystemException {
        report.warnings.add('file ${entry.key}, could not be restored');
      }
    }
    return moved;
  }

  // ------------------------------------------------------------------ remote

  RemoteConfig get remoteBackup => _service.remoteBackup;
  set remoteBackup(RemoteConfig config) => _service.remoteBackup = config;

  /// Persists a remote target. Kept out of the exported document on purpose:
  /// the archive is a thing people hand around, and this holds credentials.
  Future<void> setRemoteBackup(RemoteConfig config) =>
      _service.setRemoteBackup(config);

  /// Probes the configured target. Never throws: the answer is the message.
  Future<RemoteResult> testRemoteBackup() => _service.testRemoteBackup();

  /// Uploads the current archive right now. Throws so the UI can report a
  /// failure the user just asked for.
  Future<void> backupToRemoteNow() => _service.backupToRemoteNow();

  /// The archives already on the remote, newest first. Only names this app
  /// understands are returned, so a folder shared with other files stays clean.
  Future<List<RemoteEntry>> listRemoteBackups() => _service.listRemoteBackups();

  /// Downloads one remote archive and restores it. [name] comes from
  /// [listRemoteBackups].
  Future<BackupReport> restoreFromRemote(String name,
      {required bool overwrite}) async {
    final bytes = await _service.downloadRemoteBackup(name);
    return importBackupArchive(bytes, overwrite: overwrite);
  }

  /// The document to hand the user. Carries the provider keys in `secrets`:
  /// a backup whose restore leaves every provider unconfigured is no backup.
  String exportBackupString() => buildBackup(
        chats: _host.chats.map((c) => c.toJson()).toList(),
        personas: _host.personas.map((p) => p.toJson()).toList(),
        stickers: _host.human == null
            ? null
            : _backupItems('lib3.stickers', _host.human!.stickers.toJson()),
        memory: _host.human == null
            ? null
            : _backupItems('lib3.memory', _host.human!.memory.toJson()),
        wallet: _legacyWalletJson(),
        // MCP headers may contain bearer tokens. Keep those on this device.
        humanSettings: _host.human == null
            ? null
            : {..._host.human!.settings.toJson(), 'mcp': <Object>[]},
        tasks: _host.human?.scheduler.toJson(),
        settings: exportSettings(),
        ai: _host.ai?.settings.toJson(),
        secrets: {
          for (final provider in _host.ai?.settings.providers ?? const <Provider>[])
            if (_host.ai!.usableKeys(provider.id).firstOrNull case final key?) provider.id: key.secret,
        },
        secretPool: {
          for (final provider in _host.ai?.settings.providers ?? const <Provider>[])
            if (_host.ai!.keysOf(provider.id).length > 1)
              provider.id: _host.ai!.keysOf(provider.id).map((entry) => entry.toJson(includeId: false)).toList(),
        },
      );

  /// The fake-wallet blob from an older install. It is carried as opaque JSON
  /// for lossless restoration, never parsed into a live ledger.
  Map<String, dynamic>? _legacyWalletJson() {
    final raw = _host.prefs.getString('h_wallet');
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  bool _restoreLegacyWallet(
    Map<String, dynamic>? wallet, {
    required bool overwrite,
  }) {
    if (wallet == null) return false;
    final existingRaw = _host.prefs.getString('h_wallet');
    if (overwrite || existingRaw == null || existingRaw.trim().isEmpty) {
      final raw = jsonEncode(wallet);
      if (existingRaw == raw) return false;
      _host.prefs.setString('h_wallet', raw);
      return true;
    }
    // A merge keeps the local balance and unions transactions by id, exactly
    // like the retired ledger did. A repeated import adds nothing.
    Map<String, dynamic> local;
    try {
      final decoded = jsonDecode(existingRaw);
      if (decoded is! Map) throw const FormatException();
      local = Map<String, dynamic>.from(decoded);
    } catch (_) {
      _host.prefs.setString('h_wallet', jsonEncode(wallet));
      return true;
    }
    final txs = <Map<String, dynamic>>[];
    final ids = <String>{};
    void take(Object? raw) {
      if (raw is! List) return;
      for (final row in raw) {
        if (row is! Map) continue;
        final map = Map<String, dynamic>.from(row);
        final id = '${map['id'] ?? ''}';
        if (id.isEmpty || ids.add(id)) txs.add(map);
      }
    }

    take(local['txs']);
    final before = txs.length;
    take(wallet['txs']);
    if (txs.length == before) return false;
    local['txs'] = txs;
    _host.prefs.setString('h_wallet', jsonEncode(local));
    return true;
  }

  /// The preferences worth carrying to another phone.
  ///
  /// Not a dump of SharedPreferences: that would carry the API keys and the
  /// per chat compaction checkpoints, and a user who reads the file should not
  /// be holding credentials.
  Map<String, dynamic> exportSettings() => _host.exportSettings();

  /// Applies a file.
  ///
  /// Every section is independent and every record is applied on its own, so one
  /// unreadable conversation cannot cost the rest of the backup. That is the
  /// failure this whole change exists to remove: the loader this replaces
  /// wrapped the entire chat list in one try and cleared it on any error.
  BackupReport importBackupString(String raw, {required bool overwrite}) =>
      _applyBackupDoc(parseBackup(raw), BackupReport(), overwrite: overwrite);

  BackupReport _applyBackupDoc(BackupDoc doc, BackupReport report,
      {required bool overwrite}) {
    final picked =
        selectChats(doc, _host.chats.map((c) => c.id), overwrite: overwrite);
    report.warnings.addAll(picked.skipped);
    for (final j in picked.take) {
      try {
        final c = Chat.fromJson(j);
        _host.upsertRestoredChat(c);
        report.chats++;
        report.messages += c.msgs.length;
      } catch (e) {
        report.warnings.add('chat ${j['id']}, could not be read');
      }
    }

    for (final j in doc.personas) {
      try {
        final p = UserPersona.fromJson(j);
        if (p.id.isEmpty) continue;
        final at = _host.personas.indexWhere((e) => e.id == p.id);
        if (at >= 0 && !overwrite) continue;
        if (at >= 0) {
          _host.personas[at] = p;
        } else {
          _host.personas.add(p);
        }
        report.personas++;
      } catch (_) {
        report.warnings.add('a persona card, could not be read');
      }
    }
    if (report.personas > 0) _host.savePersonas();

    final h = _host.human;
    if (h != null) {
      report.stickers = _restoreItems(doc.stickers, 'lib3.stickers',
          h.stickers.items, (item) => item.id, UserSticker.fromJson, report,
          overwrite: overwrite);
      report.memories = _restoreItems(doc.memory, 'lib3.memory', h.memory.items,
          (item) => item.id, MemoryItem.fromJson, report,
          overwrite: overwrite);
      // A merge only writes the human section when something actually joined
      // it. Overwrite still rewrites it even when the incoming list is empty,
      // because clearing the local set is the point of that mode.
      var humanTouched = report.stickers > 0 ||
          report.memories > 0 ||
          (overwrite && (doc.stickers != null || doc.memory != null));
      if (_restoreLegacyWallet(doc.wallet, overwrite: overwrite)) {
        // The retired ledger is kept as an opaque preference so an old backup
        // survives a round trip. It never becomes runtime state or a balance.
        report.wallet = true;
        humanTouched = true;
      }
      if (doc.human != null) {
        try {
          // An initialized device keeps the assistant settings it is already
          // using; a first install still gets the backup's settings. MCP
          // entries never come from the file.
          if (overwrite || !_humanInitialized(h)) {
            h.settings = HumanSettings.fromJson(
                {...doc.human!, 'mcp': h.settings.toJson()['mcp']});
            report.human = true;
            humanTouched = true;
          }
        } catch (_) {
          report.warnings.add('the assistant settings, could not be read');
        }
      }
      if (doc.tasks != null) {
        try {
          if (overwrite) {
            h.scheduler.loadJson(doc.tasks!);
            report.tasks = doc.tasks!.length;
            humanTouched = true;
          } else {
            final added = h.scheduler.mergeJson(doc.tasks!);
            if (added > 0) {
              report.tasks = added;
              humanTouched = true;
            }
          }
        } catch (_) {
          report.warnings.add('the scheduled messages, could not be read');
        }
      }
      if (humanTouched) h.changed();
    }

    report.settings = _applySettings(doc.settings, merge: !overwrite);
    _restoreSpeech(doc.speech, report, merge: !overwrite);

    final ai = _host.ai;
    final aiInitialized = ai != null && (ai.hasStoredSettings || ai.hasAnyKey());
    final mergeAi = !overwrite && aiInitialized;
    final addedProviders = <String>{};
    if (ai != null && doc.ai != null) {
      try {
        final restored = sanitizeAiSettings(doc.ai!);
        if (!mergeAi) {
          // Explicit overwrite, or a first install with no saved AI state:
          // the backup is the configuration.
          ai.update((_) => restored);
          report.ai = true;
        } else {
          // Restoring a provider must not enroll it in a working local chain.
          final providerIds = ai.settings.providers.map((p) => p.id).toSet();
          final providers = <Provider>[];
          for (final provider in restored.providers) {
            if (providerIds.add(provider.id)) providers.add(provider);
          }
          if (providers.isNotEmpty) {
            ai.update((settings) => settings.copyWith(
                  providers: [...settings.providers, ...providers],
                ));
            report.ai = true;
          }
          addedProviders.addAll(providers.map((p) => p.id));
        }
      } catch (_) {
        report.warnings.add('the model configuration, could not be read');
      }
    }
    final secrets = doc.secrets ?? const <String, dynamic>{};
    final pools = doc.secretPool ?? const <String, dynamic>{};
    for (final providerId in {...secrets.keys, ...pools.keys}) {
      // An initialized device keeps its own key pools; a merge only supplies
      // keys for a provider the backup just added, so importing the same file
      // twice cannot duplicate or overwrite a secret.
      if (mergeAi && !addedProviders.contains(providerId)) continue;
      if (ai?.restoreKeyPool(providerId, pools[providerId]) ?? false) {
        report.secrets++;
        continue;
      }
      final value = secrets[providerId];
      if (value is String && value.trim().isNotEmpty) {
        ai?.restoreKeyPool(providerId, [{'secret': value, 'label': '\u9ed8\u8ba4'}]);
        report.secrets++;
      }
    }

    final changed = report.chats > 0 ||
        report.personas > 0 ||
        report.stickers > 0 ||
        report.memories > 0 ||
        report.wallet ||
        report.human ||
        report.tasks > 0 ||
        report.settings > 0 ||
        report.ai ||
        report.secrets > 0;
    if (report.chats > 0) {
      _host.chatsChanged();
    } else if (changed) {
      // Personas, stickers or settings changed without a chat; repaint without
      // dirtying every message row. A repeated import has nothing to do.
      _host.bump();
    }
    return report;
  }

  void _restoreSpeech(Map<String, dynamic>? speech, BackupReport report,
      {bool merge = false}) {
    final voice = _host.speech;
    if (voice == null || speech == null) return;
    // A voice endpoint this device already configured is part of the local
    // configuration too; a merge only fills a module that has never been set.
    if (merge &&
        (_host.prefs.containsKey('speech.engine') ||
            _host.prefs.containsKey('speech.baseUrl') ||
            _host.prefs.containsKey('speech.model') ||
            _host.prefs.containsKey('speech.voice') ||
            _host.prefs.containsKey('speech.speed') ||
            _host.prefs.containsKey('speech.instructions') ||
            _host.prefs.containsKey('speech.authStyle'))) {
      return;
    }
    try {
      if (speech['engine'] case final String value)
        voice.setEngine(ttsEngineOf(value));
      if (speech['baseUrl'] case final String value) voice.setBaseUrl(value);
      if (speech['model'] case final String value) voice.setModel(value);
      if (speech['voice'] case final String value) voice.setVoice(value);
      if (speech['instructions'] case final String value)
        voice.setInstructions(value);
      if (speech['speed'] case final num value)
        voice.setSpeed(value.toDouble());
      if (speech['authStyle'] case final String value)
        voice.setAuthStyle(authStyleOf(value));
    } catch (_) {
      report.warnings.add('voice settings could not be restored');
    }
  }

  /// Whether the assistant settings carry a choice this device made, rather
  /// than only the defaults every install boots with. The startup MCP refresh
  /// saves the defaults (and a generated device id) without the user changing
  /// anything, so the presence of the preference alone would misread a fresh
  /// install as configured.
  bool _humanInitialized(HumanHub h) {
    final current = Map<String, dynamic>.from(h.settings.toJson());
    final fresh = HumanSettings().toJson();
    current.remove('deviceId');
    fresh.remove('deviceId');
    return jsonEncode(current) != jsonEncode(fresh);
  }

  /// Applies the settings document. In merge mode a preference this device has
  /// already stored keeps its value; only keys the device never wrote are
  /// filled from the backup.
  int _applySettings(Map<String, dynamic> s, {bool merge = false}) =>
      _host.applySettings(s, merge: merge);
}
Map<String, dynamic> _backupItems(
        String kind, List<Map<String, dynamic>> items) =>
    {'kind': kind, 'version': 1, 'items': items};

int _restoreItems<Item>(
  Map<String, dynamic>? section,
  String kind,
  List<Item> target,
  String Function(Item) id,
  Item Function(Map<String, dynamic>) fromJson,
  BackupReport report, {
  required bool overwrite,
}) {
  if (section == null) return 0;
  final items = section['items'];
  if (section['kind'] != kind || items is! List) {
    report.warnings.add('$kind, could not be read');
    return 0;
  }
  final imported = <Item>[];
  final seen = overwrite ? <String>{} : target.map(id).toSet();
  for (final row in items) {
    try {
      final item = fromJson(row as Map<String, dynamic>);
      if (seen.add(id(item))) imported.add(item);
    } catch (_) {
      report.warnings.add('an item in $kind, could not be read');
    }
  }
  if (overwrite && (items.isEmpty || imported.isNotEmpty)) target.clear();
  target.addAll(imported);
  return imported.length;
}

/// Yields only known asset fields; a caption or prompt that happens to match a
/// file path must never be rewritten. Old messages can carry a flat `path`.
Iterable<({Map map, String key, String path})> _visitAssetFields(
    BackupDoc doc) sync* {
  Iterable<({Map map, String key, String path})> fields(
      Object? map, List<String> keys) sync* {
    if (map is! Map) return;
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.isNotEmpty)
        yield (map: map, key: key, path: value);
    }
  }

  yield* fields(doc.settings, const ['wallpaperPath']);
  for (final chat in doc.chats) {
    yield* fields(chat, const ['wallpaperPath']);
    yield* fields(chat['persona'], const ['avatarPath']);
    if (chat['msgs'] case final List messages) {
      for (final message in messages.whereType<Map>()) {
        yield* fields(message['data'], const ['path', 'thumb']);
        if (doc.version == backupVersion)
          yield* fields(message, const ['path']);
      }
    }
  }
  for (final persona in doc.personas) {
    yield* fields(persona, const ['avatarPath']);
  }
  if (doc.stickers?['items'] case final List stickers) {
    for (final sticker in stickers.whereType<Map>()) {
      if (sticker['kind'] != 'emoji')
        yield* fields(sticker, const ['value', 'thumb']);
    }
  }
}

/// Runs in a worker: rewriting the copied maps cannot mutate the live Store.
Future<Uint8List> _buildStoreBackupArchive(BackupDoc document) async {
  final assets = <String, BackupArchiveAsset>{};
  final locations = <String, String>{};
  final missing = <String>[];
  var remaining = backupAssetBudget;
  for (final (:map, :key, :path) in _visitAssetFields(document)) {
    if (!p.posix.isAbsolute(path) && !p.windows.isAbsolute(path)) continue;
    if (!locations.containsKey(path)) {
      final bytes = await _readBackupAsset(path, remaining);
      if (bytes == null) {
        missing.add(path);
        locations[path] = path;
      } else {
        final asset = BackupArchiveAsset(name: path, bytes: bytes);
        final existing = assets[asset.path];
        if (existing == null) {
          assets[asset.path] = asset;
          remaining -= bytes.length;
        } else if (existing.sha != asset.sha) {
          throw StateError(
              'Two files have the same backup asset path: ${asset.path}');
        }
        locations[path] = asset.path;
      }
    }
    map[key] = locations[path]!;
  }
  return buildJsonBackupArchive(
      document: document, assets: assets.values, missing: missing);
}

Future<Uint8List?> _readBackupAsset(String path, int remaining) async {
  if (remaining <= 0) return null;
  try {
    final file = await File(path).open();
    try {
      final size = await file.length();
      if (size <= 0 || size > remaining) return null;
      final data = await file.read(size + 1);
      return data.length == size ? data : null;
    } finally {
      await file.close();
    }
  } on FileSystemException {
    return null;
  } on ArgumentError {
    return null;
  }
}

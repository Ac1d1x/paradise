import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app_info.dart' show appVersion;
import '../ai/schema.dart';
import '../human/hub.dart';
import '../human/human_models.dart';
import '../human/sticker_lib.dart';
import '../models.dart';
import '../skills/skill_store.dart';
import 'auto_backup.dart';
import 'backup.dart';
import 'backup_archive.dart';
import 'backup_host.dart';
import 'backup_remote.dart';
import 'backup_service.dart';

class BackupCoordinator {
  BackupCoordinator(this._host);

  final BackupHost _host;
  Directory? debugBackupDocsDir;

  late final BackupService _service = BackupService(
    _host.prefs,
    onboarded: () => _host.onboarded,
    loadReliable: () => _host.loadReliable,
    exportArchive: () => exportBackupArchive(includeSecrets: false),
    notify: () => _host.bump(dataChanged: false),
    sink: MediaStoreBackupSink(),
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
    (Object?, Object?, Object?, Object?) state() => (
          _host.prefs.get(HumanHub.settingsPrefKey),
          _host.prefs.get(HumanHub.stickersPrefKey),
          _host.prefs.get(HumanHub.memoryPrefKey),
          _host.prefs.get(HumanHub.tasksPrefKey),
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
  Future<void> setAutoBackup({
    String? mode,
    int? intervalMin,
    int? windowStart,
    int? windowEnd,
  }) =>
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

  /// Whether a backup file exists at all, even one this fresh install cannot
  /// read directly. Drives the manual-pick offer in onboarding.
  Future<bool> hasAutoBackupFile() => _service.hasAutoBackupFile();

  /// Test seam: point the auto backup at a directory sink so a tick can be
  /// verified end to end without the MediaStore channel.
  set debugBackupSink(BackupSink? sink) => _service.debugBackupSink = sink;

  // ----------------------------------------------------------------- archive

  /// The unified v2 ZIP archive shared by manual, automatic, WebDAV and S3
  /// exports. Pass [includeSecrets] only for an explicit local export where
  /// the user wants API keys carried to a new device.
  Future<Uint8List> exportBackupArchive({bool includeSecrets = false}) async {
    final hub = _host.human;
    final ai = _host.ai;
    final skillEntries = await (_host.skills?.exportForBackup() ??
        Future.value(const <SkillBackupEntry>[]));
    final skillFiles = <String, Map<String, Uint8List>>{
      for (final entry in skillEntries)
        if (entry.id.isNotEmpty) entry.id: entry.files,
    };

    Map<String, dynamic>? secretPool;
    if (includeSecrets && ai != null) {
      final pools = <String, dynamic>{};
      for (final provider in ai.settings.providers) {
        final keys = ai.keysOf(provider.id);
        if (keys.isNotEmpty) {
          pools[provider.id] =
              keys.map((entry) => entry.toJson(includeId: false)).toList();
        }
      }
      if (pools.isNotEmpty) secretPool = pools;
    }

    final document = BackupDoc(
      version: backupArchiveVersion,
      appVersion: appVersion,
      exportedAt: DateTime.now(),
      chats: [for (final chat in _host.chats) chat.toJson()],
      personas: [for (final persona in _host.personas) persona.toJson()],
      settings: exportSettings(),
      ai: ai?.settings.toJson(),
      secretPool: secretPool,
      worldBooks: _host.worldBooks?.exportBackupJson(),
      skills: skillEntries.isEmpty
          ? null
          : [for (final entry in skillEntries) entry.meta],
      human: hub?.settings.toJson(),
      tasks: hub?.scheduler.toJson(),
      speech: _host.speech?.toJson(),
      stickers: hub == null
          ? null
          : _backupItems('lib3.stickers', hub.stickers.toJson()),
      memory: hub == null
          ? null
          : {'kind': 'lib3.memory', 'version': 2, ...hub.memory.toJson()},
    );
    return compute(
      _buildStoreBackupArchive,
      _ArchiveBuildRequest(document: document, skillFiles: skillFiles),
    );
  }

  /// Restores a Paradise v2 ZIP archive.
  ///
  /// The assets are unpacked into app storage first, then every path in the
  /// document that pointed at one of them is rewritten to its new home before
  /// the document is applied.
  Future<BackupReport> importBackupArchive(
    List<int> bytes, {
    required bool overwrite,
  }) async {
    final archive = await compute(parseJsonBackupArchive, bytes);
    final report = BackupReport()
      ..warnings.addAll(archive.warnings)
      ..warnings.addAll(
          archive.missing.map((path) => 'file $path was missing at export'));
    final moved = await _restoreAssets(archive.assets, report);
    final doc = archive.document;
    final missing = <String>{};
    for (final (:map, :key, :path) in _visitAssetFields(doc)) {
      if (moved[path] case final destination?) {
        map[key] = destination;
      } else if (path.startsWith('files/')) {
        if (missing.add(path)) {
          report.warnings.add('file $path, missing from the archive');
        }
        map[key] = '';
      }
    }
    return _applyBackupDoc(
      doc,
      report,
      skillFiles: archive.skillFiles,
      overwrite: overwrite,
    );
  }

  /// Writes every carried file into a fresh directory under app storage and
  /// returns a map from the archive path to the restored path.
  Future<Map<String, String>> _restoreAssets(
      Map<String, Uint8List> assets, BackupReport report) async {
    final moved = <String, String>{};
    if (assets.isEmpty) return moved;
    final Directory dir;
    try {
      final base =
          debugBackupDocsDir ?? await getApplicationDocumentsDirectory();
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

  /// Persists a remote target. Kept out of the exported archive on purpose.
  Future<void> setRemoteBackup(RemoteConfig config) =>
      _service.setRemoteBackup(config);

  /// Probes the configured target. Never throws: the answer is the message.
  Future<RemoteResult> testRemoteBackup() => _service.testRemoteBackup();

  /// Uploads the current archive right now. Throws so the UI can report a
  /// failure the user just asked for.
  Future<void> backupToRemoteNow() => _service.backupToRemoteNow();

  /// The archives already on the remote, newest first.
  Future<List<RemoteEntry>> listRemoteBackups() => _service.listRemoteBackups();

  /// Downloads one remote archive and restores it.
  Future<BackupReport> restoreFromRemote(
    String name, {
    required bool overwrite,
  }) async {
    final bytes = await _service.downloadRemoteBackup(name);
    return importBackupArchive(bytes, overwrite: overwrite);
  }

  /// The preferences worth carrying to another device.
  Map<String, dynamic> exportSettings() => _host.exportSettings();

  Future<BackupReport> _applyBackupDoc(
    BackupDoc doc,
    BackupReport report, {
    required Map<String, Map<String, Uint8List>> skillFiles,
    required bool overwrite,
  }) async {
    final picked =
        selectChats(doc, _host.chats.map((c) => c.id), overwrite: overwrite);
    report.warnings.addAll(picked.skipped);
    for (final j in picked.take) {
      try {
        final c = Chat.fromJson(j);
        _host.upsertRestoredChat(c);
        report.chats++;
        report.messages += c.msgs.length;
      } catch (_) {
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
      report.stickers = _restoreItems(
        doc.stickers,
        'lib3.stickers',
        h.stickers.items,
        (item) => item.id,
        UserSticker.fromJson,
        report,
        overwrite: overwrite,
      );
      if (doc.memory != null) {
        if (doc.memory!['kind'] != 'lib3.memory') {
          report.warnings.add('lib3.memory was not in the expected shape');
        } else {
          report.memories =
              h.memory.importAny(doc.memory, overwrite: overwrite);
        }
      }
      var humanTouched = report.stickers > 0 ||
          report.memories > 0 ||
          (overwrite && (doc.stickers != null || doc.memory != null));
      if (doc.human != null) {
        try {
          if (overwrite || !_humanInitialized(h)) {
            h.settings = HumanSettings.fromJson(doc.human!);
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

    if (doc.worldBooks != null && _host.worldBooks != null) {
      try {
        report.worldBooks = await _host.worldBooks!.importBackupJson(
          doc.worldBooks!,
          overwrite: overwrite,
        );
      } catch (_) {
        report.warnings.add('world books could not be read');
      }
    }

    if (doc.skills != null && _host.skills != null) {
      try {
        final entries = <SkillBackupEntry>[
          for (final meta in doc.skills!)
            if (meta['id'] case final String id
                when skillFiles[id] != null &&
                    skillFiles[id]!.containsKey('SKILL.md'))
              SkillBackupEntry(meta: meta, files: skillFiles[id]!),
        ];
        report.skills = await _host.skills!.importFromBackup(
          entries,
          overwrite: overwrite,
        );
      } catch (_) {
        report.warnings.add('skills could not be restored');
      }
    }

    report.settings = _host.applySettings(doc.settings, merge: !overwrite);
    _restoreSpeech(doc.speech, report, merge: !overwrite);

    final ai = _host.ai;
    final aiInitialized = ai != null && (ai.hasStoredSettings || ai.hasAnyKey());
    final mergeAi = !overwrite && aiInitialized;
    final addedProviders = <String>{};
    if (ai != null && doc.ai != null) {
      try {
        final restored = AiGatewaySettings.fromJson(doc.ai!);
        if (!mergeAi) {
          ai.update((_) => restored);
          report.ai = true;
        } else {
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
    final pools = doc.secretPool ?? const <String, dynamic>{};
    if (ai != null && pools.isNotEmpty) {
      for (final entry in pools.entries) {
        final providerId = entry.key;
        final canRestore = !mergeAi ||
            addedProviders.contains(providerId) ||
            ai.keysOf(providerId).isEmpty;
        if (!canRestore) continue;
        if (ai.restoreKeyPool(providerId, entry.value)) {
          report.secrets++;
        }
      }
    }

    if (report.chats > 0) {
      _host.chatsChanged();
    } else if (report.hasChanges) {
      _host.bump();
    }
    return report;
  }

  void _restoreSpeech(
    Map<String, dynamic>? speech,
    BackupReport report, {
    bool merge = false,
  }) {
    final voice = _host.speech;
    if (voice == null || speech == null) return;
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
      if (speech['engine'] case final String value) {
        voice.setEngine(ttsEngineOf(value));
      }
      if (speech['baseUrl'] case final String value) voice.setBaseUrl(value);
      if (speech['model'] case final String value) voice.setModel(value);
      if (speech['voice'] case final String value) voice.setVoice(value);
      if (speech['instructions'] case final String value) {
        voice.setInstructions(value);
      }
      if (speech['speed'] case final num value) {
        voice.setSpeed(value.toDouble());
      }
      if (speech['authStyle'] case final String value) {
        voice.setAuthStyle(authModeOf(value));
      }
    } catch (_) {
      report.warnings.add('voice settings could not be restored');
    }
  }

  bool _humanInitialized(HumanHub h) {
    if (h.hasStoredSettings) return true;
    final current = Map<String, dynamic>.from(h.settings.toJson());
    final fresh = HumanSettings().toJson();
    return jsonEncode(current) != jsonEncode(fresh);
  }
}

class _ArchiveBuildRequest {
  const _ArchiveBuildRequest({
    required this.document,
    required this.skillFiles,
  });

  final BackupDoc document;
  final Map<String, Map<String, Uint8List>> skillFiles;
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
/// file path must never be rewritten.
Iterable<({Map map, String key, String path})> _visitAssetFields(
    BackupDoc doc) sync* {
  Iterable<({Map map, String key, String path})> fields(
      Object? map, List<String> keys) sync* {
    if (map is! Map) return;
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.isNotEmpty) {
        yield (map: map, key: key, path: value);
      }
    }
  }

  yield* fields(doc.settings, const ['wallpaperPath']);
  for (final chat in doc.chats) {
    yield* fields(chat, const ['wallpaperPath']);
    yield* fields(chat['persona'], const ['avatarPath']);
    if (chat['msgs'] case final List messages) {
      for (final message in messages.whereType<Map>()) {
        yield* fields(message['data'], const ['path', 'thumb']);
      }
    }
  }
  for (final persona in doc.personas) {
    yield* fields(persona, const ['avatarPath']);
  }
  if (doc.stickers?['items'] case final List stickers) {
    for (final sticker in stickers.whereType<Map>()) {
      if (sticker['kind'] != 'emoji') {
        yield* fields(sticker, const ['value', 'thumb']);
      }
    }
  }
}

/// Runs in a worker: rewriting the copied maps cannot mutate the live Store.
Future<Uint8List> _buildStoreBackupArchive(_ArchiveBuildRequest req) async {
  final document = req.document;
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
    document: document,
    assets: assets.values,
    skillFiles: req.skillFiles,
    missing: missing,
  );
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

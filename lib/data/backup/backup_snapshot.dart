import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app_info.dart' show appVersion;
import '../models.dart';
import '../media_fields.dart';
import '../skills/skill_store.dart';
import 'auto_backup.dart';
import 'backup.dart';
import 'backup_archive.dart';
import 'backup_host.dart';
import 'backup_remote.dart';
import 'backup_service.dart';

class BackupCoordinator {
  BackupCoordinator(this._host, this._prefs);
  final SharedPreferences _prefs;

  final BackupHost _host;
  Directory? debugBackupDocsDir;

  late final BackupService _service = BackupService(
    _prefs,
    onboarded: () => _host.onboarded,
    streaming: () => _host.streaming,
    loadReliable: () => _host.loadReliable,
    exportArchive: () => exportBackupArchive(includeSecrets: false),
    notify: () => _host.bump(dataChanged: false),
    sink: MediaStoreBackupSink(),
  );

  /// Loads policy and target preferences without scheduling a write.
  void load() => _service.load();

  void markDirty() => _service.markDirty();

  bool _closed = false;
  Future<BackupReport>? _restore;
  bool get restoring => _restore != null;

  Future<void> close() async {
    _closed = true;
    try {
      await _restore;
    } finally {
      await _service.close();
    }
  }

  Future<void> tick({DateTime? at, bool force = false}) =>
      _service.tick(at: at, force: force);

  // ---------------------------------------------------------- auto backup

  AutoBackup get autoBackup => _service.autoBackup;
  set autoBackup(AutoBackup policy) => _service.autoBackup = policy;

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
  Future<BackupResult> backupNow() => _service.backupNow();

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
    if (_closed || restoring) throw StateError('Backup paused');
    await _host.worldBooks?.flush();
    final hub = _host.human?.exportBackup();
    final ai = _host.ai;
    final skillEntries = await (_host.skills?.exportForBackup() ??
        Future.value(const <SkillBackupEntry>[]));
    final skillFiles = <String, Map<String, Uint8List>>{
      for (final entry in skillEntries)
        if (entry.id.isNotEmpty) entry.id: entry.files,
    };

    final snapshot = await _host.exportChats();
    final document = BackupDoc(
      version: backupArchiveVersion,
      appVersion: appVersion,
      exportedAt: DateTime.now(),
      chats: snapshot.chats,
      recall: snapshot.recall,
      personas: _host.exportPersonas(),
      settings: exportSettings(),
      ai: ai?.exportBackup(),
      secretPool: includeSecrets ? ai?.exportSecrets() : null,
      worldBooks: _host.worldBooks?.exportBackupJson(),
      skills: _host.skills == null
          ? null
          : [for (final entry in skillEntries) entry.meta],
      human: hub?.settings,
      tasks: hub?.tasks,
      speech: _host.speech?.exportBackup(),
      stickers: hub?.stickers,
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
    if (_closed || restoring) throw StateError('Backup restore unavailable');
    _service.paused = true;
    try {
      return await (_restore = _import(bytes, overwrite));
    } finally {
      _restore = null;
      _service.paused = false;
    }
  }

  Future<BackupReport> _import(List<int> bytes, bool overwrite) async {
    await _service.waitForWrites();
    final archive = await compute(parseJsonBackupArchive, bytes);
    if (overwrite && archive.warnings.isNotEmpty) {
      throw FormatException(archive.warnings.join(', '));
    }
    final report = BackupReport()
      ..warnings.addAll(archive.warnings)
      ..warnings.addAll(
          archive.missing.map((path) => 'file $path was missing at export'));
    final moved = await _restoreAssets(archive.assets, report, overwrite);
    final doc = archive.document;
    final missing = <String>{};
    for (final (:map, :key, :path) in _visitAssetFields(doc)) {
      if (moved[path] case final destination?) {
        map[key] = destination;
      } else if (path.startsWith('files/')) {
        if (overwrite) throw FormatException('Missing file $path');
        if (missing.add(path)) {
          report.warnings.add('file $path, missing from the archive');
        }
        map[key] = '';
      }
    }
    final ids = <String>{
      if (overwrite)
        for (final c in doc.chats)
          if (c['id'] case final String id) id
    };
    try {
      await _host.beginRestore(ids);
      return await _applyBackupDoc(doc, report,
          skillFiles: archive.skillFiles, overwrite: overwrite);
    } finally {
      _host.endRestore(ids);
    }
  }

  /// Writes every carried file into a fresh directory under app storage and
  /// returns a map from the archive path to the restored path.
  Future<Map<String, String>> _restoreAssets(Map<String, Uint8List> assets,
      BackupReport report, bool overwrite) async {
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
      if (overwrite) rethrow;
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
        if (overwrite) rethrow;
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
    final picked = selectChats(doc, _host.chatIds, overwrite: overwrite);
    report.warnings.addAll(picked.skipped);
    final chats = <Chat>[];
    final ids = <String>{};
    for (final j in picked.take) {
      try {
        final c = Chat.fromJson(j);
        if (!ids.add(c.id) || c.id == 'global') {
          throw const FormatException('Invalid chat ID');
        }
        chats.add(c);
      } catch (_) {
        if (overwrite &&
            (_host.chatIds.contains(j['id']) || ids.contains(j['id']))) {
          rethrow;
        }
        report.warnings.add('chat ${j['id']}, could not be read');
      }
    }
    Future<void> commitChats() async {
      if (overwrite) {
        await _host.replaceChats(chats, doc.recall);
        report.chats = chats.length;
        report.messages = chats.fold<int>(0, (n, c) => n + c.msgs.length);
        return;
      }
      for (final c in chats) {
        try {
          await _host.upsertRestoredChat(c, doc.recall?[c.id]);
          report.chats++;
          report.messages += c.msgs.length;
        } catch (_) {
          report.warnings.add('chat ${c.id}, could not be restored');
        }
      }
      if (doc.recall?['global'] case final global?) {
        try {
          await _host.restoreGlobalRecall(global, overwrite: false);
        } catch (_) {
          report.warnings.add('global recall could not be restored');
        }
      }
    }

    Future<void> commitBooks() async {
      if (doc.worldBooks == null || _host.worldBooks == null) {
        return commitChats();
      }
      try {
        report.worldBooks = await _host.worldBooks!.importBackupJson(
            doc.worldBooks!,
            overwrite: overwrite,
            conflict: (id) =>
                report.warnings.add('world book $id, already here'),
            commit: commitChats);
      } catch (_) {
        if (overwrite) rethrow;
        report.warnings.add('world books could not be restored');
        await commitChats();
      }
    }

    if (doc.skills != null && _host.skills != null) {
      try {
        report.skills = await _host.skills!.importFromBackup([
          for (final meta in doc.skills!)
            SkillBackupEntry(meta: meta, files: skillFiles[meta['id']]!),
        ],
            overwrite: overwrite,
            conflict: (id) => report.warnings.add('skill $id, already here'),
            commit: commitBooks);
      } catch (_) {
        if (overwrite) rethrow;
        report.warnings.add('skills could not be restored');
        await commitBooks();
      }
    } else {
      await commitBooks();
    }
    _host.importPersonas(doc, report, overwrite: overwrite);
    _host.human?.importBackup(doc, report, overwrite: overwrite);
    final legacyMonologue = _host.human?.settings.legacyInnerMonologueEnabled;
    if (legacyMonologue != null) {
      _host.migrateLegacyInnerMonologue(legacyMonologue);
    }
    report.settings += _host.applySettings(doc.settings, merge: !overwrite);
    _host.speech?.importBackup(doc.speech, report, merge: !overwrite);

    _host.ai?.importBackup(doc, report, overwrite: overwrite);
    if (report.chats > 0) {
      _host.restoreCompleted();
    } else if (report.hasChanges) {
      _host.bump();
    }
    return report;
  }
}

Iterable<({Map map, String key, String path})> _visitAssetFields(
        BackupDoc doc) =>
    mediaFields(
      settings: doc.settings,
      chats: doc.chats,
      personas: doc.personas,
      stickers: doc.stickers?['items'] is List
          ? doc.stickers!['items'] as List
          : const [],
    );

class _ArchiveBuildRequest {
  const _ArchiveBuildRequest({
    required this.document,
    required this.skillFiles,
  });

  final BackupDoc document;
  final Map<String, Map<String, Uint8List>> skillFiles;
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

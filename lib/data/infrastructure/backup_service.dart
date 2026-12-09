import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auto_backup.dart';
import '../backup_remote.dart';
import '../full_backup.dart';

/// Schedules and transports backups. The caller supplies the curated archive
/// so only the application decides what data can leave the device.
class BackupService {
  BackupService(
    SharedPreferences prefs, {
    required bool Function() onboarded,
    required bool Function() loadReliable,
    required Future<Uint8List> Function() exportArchive,
    required void Function() notify,
    BackupSink? sink,
    FullBackupSink? fullSink,
  })  : _prefs = prefs,
        _onboarded = onboarded,
        _loadReliable = loadReliable,
        _exportArchive = exportArchive,
        _notify = notify,
        _backupSink = sink,
        _fullSink = fullSink;

  final SharedPreferences _prefs;
  final bool Function() _onboarded;
  final bool Function() _loadReliable;
  final Future<Uint8List> Function() _exportArchive;
  final void Function() _notify;

  AutoBackup autoBackup = AutoBackup();

  /// The configured target holds credentials and stays in preferences, not
  /// in the curated backup document.
  RemoteConfig remoteBackup = RemoteConfig();

  BackupSink? _backupSink;
  final FullBackupSink? _fullSink;
  FullBackupSink? _debugFullSink;
  int _dataVersion = 0;
  bool _backupDirty = true;
  Future<void>? _backupJob;
  bool _fullBackupRunning = false;
  Directory? debugBackupDocsDir;

  /// Loads policy and target preferences without scheduling a write.
  void load() {
    autoBackup
      ..mode = _prefs.getString('autoBackup.mode') ?? 'change'
      ..intervalMin = _prefs.getInt('autoBackup.intervalMin') ?? 720
      ..windowStart = _prefs.getInt('autoBackup.windowStart') ?? 180
      ..windowEnd = _prefs.getInt('autoBackup.windowEnd') ?? 300
      ..lastAt = _prefs.getInt('autoBackup.lastAt') ?? 0;

    final raw = _prefs.getString('backup.remote');
    if (raw == null || raw.isEmpty) return;
    try {
      remoteBackup =
          RemoteConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // a damaged blob reads as unset; never let it stop the app
    }
  }

  /// The revision is only meaningful within this instance's lifetime; an edit
  /// during a write must remain newer than the last backed-up revision.
  void markDirty() => _dataVersion++;

  /// Persists the policy; turning a mode on kicks an immediate write so the
  /// switch never sits on an empty promise.
  Future<void> setAutoBackup({
    String? mode,
    int? intervalMin,
    int? windowStart,
    int? windowEnd,
  }) async {
    final policy = autoBackup;
    if (mode != null) policy.mode = mode;
    if (intervalMin != null) policy.intervalMin = intervalMin;
    if (windowStart != null) policy.windowStart = windowStart;
    if (windowEnd != null) policy.windowEnd = windowEnd;
    await _prefs.setString('autoBackup.mode', policy.mode);
    await _prefs.setInt('autoBackup.intervalMin', policy.intervalMin);
    await _prefs.setInt('autoBackup.windowStart', policy.windowStart);
    await _prefs.setInt('autoBackup.windowEnd', policy.windowEnd);
    if (policy.enabled) await backupNow();
    _notify();
  }

  Future<void> tick({DateTime? at, bool force = false}) async {
    if (_backupJob != null || (!force && !_onboarded())) return;
    final policy = autoBackup;
    final sink = _backupSink;
    if (sink == null) return;
    if (!_loadReliable()) {
      // A partial read is not a backup. Leave the previous fixed-name archive
      // and the remote copy taken from it untouched, including when the user
      // asks for an immediate write from this entry; an explicit export through
      // the save dialog still writes whatever is readable.
      _backupDirty = true;
      return;
    }
    final now = at ?? DateTime.now();
    final fingerprint = _dataVersion;
    final changed = _backupDirty || fingerprint != policy.lastHash;
    if (!force && !policy.shouldRun(now, dataChanged: changed)) return;
    final job = _writeBackups(sink, now, fingerprint, fullSnapshot: force);
    _backupJob = job;
    try {
      await job;
    } finally {
      _backupJob = null;
    }
  }

  /// Waits for the current local archive and full snapshot, if any. The
  /// automatic remote copy remains best effort and does not hold up that job.
  Future<void> waitForWrites() async {
    await _backupJob;
  }

  Future<void> _writeBackups(
    BackupSink sink,
    DateTime now,
    int fingerprint, {
    required bool fullSnapshot,
  }) async {
    final Uint8List bytes;
    try {
      bytes = await _exportArchive();
      await sink.write(bytes);
      autoBackup.noteSuccess(now, fingerprint);
      _backupDirty = false;
      await _prefs.setInt('autoBackup.lastAt', autoBackup.lastAt);
    } catch (_) {
      _backupDirty = true;
      return;
    }
    _notify();
    unawaited(_uploadRemote(bytes));
    await _writeFullBackup(force: fullSnapshot);
  }

  /// Forces a write immediately, whatever the schedule says.
  Future<void> backupNow() => tick(force: true);

  /// The backup an onboarding restore can offer. Null when none exists.
  Future<Uint8List?> readAutoBackup() async {
    final sink = _backupSink;
    if (sink == null) return null;
    try {
      final raw = await sink.read();
      if (raw == null || raw.isEmpty) return null;
      return raw is Uint8List ? raw : Uint8List.fromList(raw);
    } catch (_) {
      return null;
    }
  }

  /// Whether a backup file exists at all, even one this fresh install cannot
  /// read directly. Drives the manual-pick offer in onboarding.
  Future<bool> hasAutoBackupFile() async {
    final sink = _backupSink;
    if (sink == null) return false;
    try {
      return await sink.exists();
    } catch (_) {
      return false;
    }
  }

  set debugBackupSink(BackupSink? sink) => _backupSink = sink;

  set debugFullBackupSink(FullBackupSink? sink) => _debugFullSink = sink;

  /// The full snapshot has a daily cadence regardless of the curated policy.
  static const _fullBackupGapMs = 24 * 60 * 60 * 1000;

  /// Builds the full snapshot off-isolate and hands the sink a file, not a
  /// byte array that would exceed Binder's transaction limit. A forced backup
  /// writes both artifacts immediately; a scheduled tick respects the daily gap.
  Future<void> _writeFullBackup({bool force = false}) async {
    final sink = _debugFullSink ?? _fullSink;
    if (sink == null) return;
    if (!_loadReliable()) return;
    if (_fullBackupRunning) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        now - (_prefs.getInt('autoBackup.fullAt') ?? 0) < _fullBackupGapMs) {
      return;
    }
    _fullBackupRunning = true;
    File? zip;
    try {
      final prefs = <String, Object?>{
        for (final key in _prefs.getKeys()) key: _prefs.get(key),
      };
      zip = await compute(
        runFullBackupJob,
        FullBackupJob(
          docsPath:
              (debugBackupDocsDir ?? await getApplicationDocumentsDirectory())
                  .path,
          dbDirPath: await FullBackup.dbDirPath(),
          tmpPath: (await getTemporaryDirectory()).path,
          prefs: prefs,
        ),
      );
      if (zip == null) return;
      await sink.writeFile(zip);
      await _prefs.setInt('autoBackup.fullAt', now);
    } catch (_) {
      // A failed snapshot must never fail the curated archive's
      // bookkeeping, and never marks the store dirty again either.
    } finally {
      _fullBackupRunning = false;
      if (zip != null) {
        try {
          if (await zip.exists()) await zip.delete();
        } catch (_) {}
      }
    }
  }

  /// The full zip backup a reinstall can offer. Null when none exists.
  Future<Uint8List?> readFullBackup() async {
    final sink = _fullSink;
    if (sink == null) return null;
    try {
      final raw = await sink.read();
      return raw == null || raw.isEmpty ? null : raw;
    } catch (_) {
      return null;
    }
  }

  /// Whether a full zip backup file exists at all, readable or not.
  Future<bool> hasFullBackupFile() async {
    final sink = _fullSink;
    if (sink == null) return false;
    try {
      return await sink.exists();
    } catch (_) {
      return false;
    }
  }

  /// Persists a remote target without embedding its credentials in an export.
  Future<void> setRemoteBackup(RemoteConfig config) async {
    remoteBackup = config;
    await _prefs.setString('backup.remote', jsonEncode(config.toJson()));
    _notify();
  }

  /// Probes the configured target. Never throws: the answer is the message.
  Future<RemoteResult> testRemoteBackup() async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) return const RemoteResult(false, 'Not configured.');
    try {
      return await cfg.build().test();
    } catch (error) {
      return RemoteResult(false, '$error');
    }
  }

  /// Uploads the current archive right now. Throws so the UI can report a
  /// failure the user just asked for.
  Future<void> backupToRemoteNow() async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) throw StateError('Remote backup is not configured.');
    if (!_loadReliable()) {
      throw StateError(
          'Cannot upload a backup because not all chats were loaded.');
    }
    final at = DateTime.now();
    await cfg.build().upload(await _exportArchive(), remoteBackupFileName(at));
    await _prefs.setString('backup.remoteDate', _remoteDay(at));
  }

  /// The archives already on the remote, newest first. Only names this app
  /// understands are returned, so a folder shared with other files stays clean.
  Future<List<RemoteEntry>> listRemoteBackups() async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) return const [];
    final entries = await cfg.build().list();
    return entries
        .where((entry) =>
            entry.name.endsWith('.$autoBackupExt') ||
            entry.name.endsWith('.json'))
        .toList()
      ..sort((first, second) => second.name.compareTo(first.name));
  }

  /// Downloads one archive; applying the decoded data belongs to the caller.
  Future<Uint8List> downloadRemoteBackup(String name) async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) throw StateError('Remote backup is not configured.');
    return cfg.build().download(name);
  }

  /// The automatic remote copy: at most once a day, named by that day.
  Future<void> _uploadRemote(Uint8List bytes) async {
    final cfg = remoteBackup;
    if (!cfg.enabled || !cfg.isConfigured) return;
    final at = DateTime.now();
    final day = _remoteDay(at);
    if ((_prefs.getString('backup.remoteDate') ?? '') == day) return;
    try {
      await cfg.build().upload(bytes, remoteBackupFileName(at));
      await _prefs.setString('backup.remoteDate', day);
      _notify();
    } catch (_) {
      // remote is best effort; the local copy already succeeded, and a failure
      // leaves the date unset so the next tick tries again the same day
    }
  }

  static String _remoteDay(DateTime at) {
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${at.year}-${pad(at.month)}-${pad(at.day)}';
  }
}

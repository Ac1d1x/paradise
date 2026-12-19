import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import 'auto_backup.dart';
import 'backup_remote.dart';

enum BackupResult { written, skipped, failed }

/// Schedules and transports unified v2 backups (local MediaStore/directory
/// automatic copy + optional WebDAV / S3 remote copies).
class BackupService {
  BackupService(
    SharedPreferences prefs, {
    required bool Function() onboarded,
    required bool Function() loadReliable,
    required Future<Uint8List> Function() exportArchive,
    required void Function() notify,
    this.streaming,
    BackupSink? sink,
  })  : _prefs = prefs,
        _onboarded = onboarded,
        _loadReliable = loadReliable,
        _exportArchive = exportArchive,
        _notify = notify,
        _backupSink = sink;

  final SharedPreferences _prefs;
  final bool Function() _onboarded;
  final bool Function() _loadReliable;
  final Future<Uint8List> Function() _exportArchive;
  final void Function() _notify;

  AutoBackup autoBackup = AutoBackup();

  /// The configured target holds credentials and stays in preferences, not
  /// in the exported backup archive.
  RemoteConfig remoteBackup = RemoteConfig();

  BackupSink? _backupSink;
  int _dataVersion = 0;
  bool _revisionFailed = false;
  final bool Function()? streaming;
  DateTime? _deferredSince;
  Future<void> _revisionWrite = Future.value();
  static const _pending = 'autoBackup.pendingRevision';
  static const _archived = 'autoBackup.archivedRevision';
  Future<BackupResult>? _backupJob;
  Future<void>? _remoteJob;
  bool paused = false;
  bool _closed = false;

  Future<void> close() async {
    _closed = true;
    await waitForWrites();
    await _remoteJob;
  }

  /// Loads policy and target preferences without scheduling a write.
  void load() {
    _dataVersion = _prefs.getInt(_pending) ?? 1;
    autoBackup
      ..lastHash = _prefs.getInt(_archived) ?? 0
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
      // A damaged blob reads as unset; never let it stop the app.
    }
  }

  // Persist one revision per dirty period. A new edit while the archive is
  // in flight needs a distinct revision so success cannot swallow it.
  int? _writingRevision;
  void markDirty() {
    if (_closed) return;
    if (_dataVersion > autoBackup.lastHash && _writingRevision != _dataVersion) {
      return;
    }
    final revision = ++_dataVersion;
    _revisionWrite = _revisionWrite
        .then((_) => _persistRevision(revision))
        .catchError((Object _) {
      _revisionFailed = true;
    });
  }

  Future<void> _persistRevision(int revision) async {
    if (!await _prefs.setInt(_pending, revision)) {
      throw StateError('Could not persist pending backup revision');
    }
    _revisionFailed = false;
  }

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

  Future<BackupResult> tick({DateTime? at, bool force = false}) async {
    if (_closed || paused || _backupJob != null || (!force && !_onboarded())) {
      return BackupResult.skipped;
    }
    final policy = autoBackup;
    final sink = _backupSink;
    if (sink == null) return BackupResult.skipped;
    if (!_loadReliable()) {
      // A partial read is not a backup. Leave the previous fixed-name archive
      // and the remote copy taken from it untouched.
      markDirty();
      return BackupResult.skipped;
    }
    final now = at ?? DateTime.now();
    final fingerprint = _dataVersion;
    final changed = fingerprint != policy.lastHash;
    if (!force && !policy.shouldRun(now, dataChanged: changed)) {
      if (policy.enabled &&
          _prefs.getBool('backup.remotePending') == true &&
          _remoteJob == null) {
        await _startRemoteRetry();
      }
      return BackupResult.skipped;
    }
    if (!force && streaming?.call() == true) {
      _deferredSince ??= now;
      if (now.difference(_deferredSince!) < const Duration(minutes: 2)) {
        return BackupResult.skipped;
      }
    }
    _deferredSince = null;
    _writingRevision = fingerprint;
    final job = _writeBackup(sink, now, fingerprint);
    _backupJob = job;
    try {
      return await job;
    } finally {
      _writingRevision = null;
      _backupJob = null;
    }
  }

  /// Waits for the current local archive write, if any. The automatic remote
  /// copy remains best effort and does not hold up that job.
  Future<void> waitForWrites() async {
    await _backupJob;
    await _revisionWrite;
    if (_revisionFailed) await _persistRevision(_dataVersion);
  }

  Future<BackupResult> _writeBackup(
    BackupSink sink,
    DateTime now,
    int fingerprint,
  ) async {
    final Uint8List bytes;
    try {
      await _revisionWrite;
      if (_revisionFailed) await _persistRevision(_dataVersion);
      bytes = await _exportArchive();
      await sink.write(bytes);
      if (!await _prefs.setInt(_archived, fingerprint)) {
        throw StateError('Backup revision write failed');
      }
      autoBackup.noteSuccess(now, fingerprint);
      await _prefs.setInt('autoBackup.lastAt', autoBackup.lastAt);
    } catch (_) {
      markDirty();
      return BackupResult.failed;
    }
    _notify();
    if (_remoteJob == null) unawaited(_startRemote(bytes));
    return BackupResult.written;
  }

  /// Forces a write immediately, whatever the schedule says.
  Future<BackupResult> backupNow() => tick(force: true);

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
    if (_closed || paused) throw StateError('Backup is paused');
    final cfg = remoteBackup;
    if (!cfg.isConfigured) throw StateError('Remote backup is not configured.');
    if (!_loadReliable()) {
      throw StateError(
          'Cannot upload a backup because not all chats were loaded.');
    }
    final at = DateTime.now();
    await _upload(cfg, await _exportArchive(), at);
    await _recordRemote(_remoteDay(at));
  }

  /// The archives already on the remote, newest first. Only `.zip` files this
  /// app understands are returned, so a shared folder stays clean.
  Future<List<RemoteEntry>> listRemoteBackups() async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) return const [];
    final entries = await cfg.build().list();
    return entries
        .where((entry) => entry.name.endsWith('.$autoBackupExt'))
        .toList()
      ..sort((first, second) => second.name.compareTo(first.name));
  }

  /// Downloads one archive; applying the decoded data belongs to the caller.
  Future<Uint8List> downloadRemoteBackup(String name) async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) throw StateError('Remote backup is not configured.');
    return cfg.build().download(name);
  }

  Future<void> _upload(RemoteConfig cfg, Uint8List bytes, DateTime at) async {
    final remote = cfg.build();
    final today = remoteBackupFileName(at);
    await remote.upload(bytes, today);
    if (cfg.keepDaily <= 0) return;
    // Retire only dated archives older than the successful upload. Ignore
    // unrelated objects and nested folders in a shared remote.
    try {
      final dated = RegExp(r'^paradise-[0-9]{8}\.zip$');
      final names = (await remote.list())
          .map((entry) => entry.name)
          .where((name) => dated.hasMatch(name) && name.compareTo(today) < 0)
          .toSet()
          .toList()
        ..sort((a, b) => b.compareTo(a));
      for (final name in names.skip(cfg.keepDaily - 1)) {
        await remote.delete(name);
      }
    } catch (_) {
      // The archive is durable. Retry cleanup after the next upload.
    }
  }

  Future<void> _recordRemote(String day) async {
    if (!await _prefs.setString('backup.remoteDate', day)) {
      throw StateError('Remote date write failed');
    }
    await _prefs.remove('backup.remotePending');
  }

  Future<void> _startRemoteRetry() async {
    final bytes = await readAutoBackup();
    if (bytes != null && !_closed && !paused && _remoteJob == null) {
      await _startRemote(bytes);
    }
  }

  Future<void> _startRemote(Uint8List bytes) =>
      _remoteJob = _uploadRemote(bytes)
          .catchError((Object _) {})
          .whenComplete(() => _remoteJob = null);

  /// The automatic remote copy: at most once a day, named by that day.
  Future<void> _uploadRemote(Uint8List bytes) async {
    final cfg = remoteBackup;
    if (!cfg.enabled || !cfg.isConfigured) return;
    final at = DateTime.now();
    final day = _remoteDay(at);
    if ((_prefs.getString('backup.remoteDate') ?? '') == day) return;
    try {
      await _upload(cfg, bytes, at);
      await _recordRemote(day);
      _notify();
    } catch (_) {
      await _prefs.setBool('backup.remotePending', true);
    }
  }

  static String _remoteDay(DateTime at) {
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${at.year}-${pad(at.month)}-${pad(at.day)}';
  }
}

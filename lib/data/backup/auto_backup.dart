import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

/// Automatic backup policy and the place it writes to.
///
/// The policy is deliberately pure: [AutoBackup] decides *when*, the store
/// decides *what* (it owns the archive) and a [BackupSink] decides *where*.
/// All three can be tested without each other.
///
/// Modes:
///   change   – run shortly after real data changes (the default)
///   interval – run when at least [intervalMin] minutes passed since lastAt
///   window   – run once a day while now is inside [windowStart, windowEnd)
///   off      – never
class AutoBackup {
  String mode = 'change';
  int intervalMin = 720;
  int windowStart = 180; // 03:00
  int windowEnd = 300; // 05:00

  /// Last successful write, ms epoch.
  int lastAt = 0;

  /// The last successfully archived Store revision.
  int lastHash = 0;

  bool get enabled => mode != 'off';

  bool shouldRun(DateTime now,
      {required bool dataChanged, int minGapMs = 45000}) {
    switch (mode) {
      case 'change':
        // the store debounces dirty marks; this gap keeps one editing burst
        // from producing a backup per keystroke flush
        return dataChanged && now.millisecondsSinceEpoch - lastAt >= minGapMs;
      case 'interval':
        return now.millisecondsSinceEpoch - lastAt >= intervalMin * 60000;
      case 'window':
        if (windowEnd <= windowStart) return false;
        final mins = now.hour * 60 + now.minute;
        if (mins < windowStart || mins >= windowEnd) return false;
        // once per day: inside the window, only run if we have not written
        // since the window opened today
        final open = DateTime(
            now.year, now.month, now.day, windowStart ~/ 60, windowStart % 60);
        return lastAt < open.millisecondsSinceEpoch;
      default:
        return false;
    }
  }

  void noteSuccess(DateTime at, int hash) {
    lastAt = at.millisecondsSinceEpoch;
    lastHash = hash;
  }
}

/// Where an automatic backup lands. Two shapes: the MediaStore one, which
/// survives an uninstall because the file lives in the shared Downloads
/// collection, and a plain directory one, which is the fallback on platforms
/// without that channel and in tests.
///
/// A sink moves opaque archive bytes. Each successful write replaces the
/// fixed-name backup, staging the new bytes first so a failed write cannot
/// truncate the previous copy.
abstract class BackupSink {
  Future<void> write(List<int> bytes);
  Future<List<int>?> read();
  Future<bool> exists();
}

const autoBackupFileName = 'paradise_autobackup.zip';

/// Alias for the fixed-name automatic archive.
const autoBackupName = autoBackupFileName;
const autoBackupExt = 'zip';

/// Dated remote copies have independent retention from the local fixed-name
/// automatic backup.
String remoteBackupFileName(DateTime at) {
  String p(int v) => v.toString().padLeft(2, '0');
  return 'paradise-${at.year}${p(at.month)}${p(at.day)}.$autoBackupExt';
}

class DirBackupSink implements BackupSink {
  DirBackupSink(this.dir);

  final Directory dir;

  File get _file => File('${dir.path}/$autoBackupName');

  @override
  Future<void> write(List<int> bytes) => _writeAtomically(
      dir, autoBackupName, (temp) => temp.writeAsBytes(bytes, flush: true));

  @override
  Future<List<int>?> read() => _readFile(_file);

  @override
  Future<bool> exists() => _file.exists();
}

/// MediaStore-backed sink (Android). A backup that only lives in app-private
/// storage dies with the app, which is the failure the auto backup exists to
/// prevent; Downloads via MediaStore is the one place a modern Android app can
/// write without storage permission that outlives an uninstall. Any channel
/// failure drops to the private directory sink: a fragile private backup still
/// beats none.
class MediaStoreBackupSink implements BackupSink {
  static const _privateKey = 'autoBackup.private';
  BackupSink? _fallback;

  Future<bool> get _private async =>
      (await SharedPreferences.getInstance()).getBool(_privateKey) ?? false;

  Future<void> _record(bool usePrivate) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_privateKey, usePrivate)) {
      throw StateError('Could not record backup destination');
    }
  }

  bool _broken = false;

  Future<BackupSink> _fb() async =>
      _fallback ??= DirBackupSink(await _privateBackupDir());

  @override
  Future<void> write(List<int> bytes) async {
    if (_broken) {
      await (await _fb()).write(bytes);
      return _record(true);
    }
    Directory? staging;
    try {
      final tmp = await getTemporaryDirectory();
      await tmp.create(recursive: true);
      staging = await tmp.createTemp('paradise-backup-');
      final file = await File('${staging.path}/$autoBackupName')
          .writeAsBytes(bytes, flush: true);
      await _channel.invokeMethod<void>('write', {'path': file.path});
      await _record(false);
      return;
    } on MissingPluginException {
      _broken = true;
    } on PlatformException {
      // A private copy is still useful when MediaStore refuses the write.
    } on FileSystemException {
      // The cache may be inaccessible even though the documents path works.
    } on MissingPlatformDirectoryException {
      // Try the documents path if the platform has no cache directory.
    } finally {
      if (staging != null) await _deleteQuietly(staging, recursive: true);
    }
    await (await _fb()).write(bytes);
    await _record(true);
  }

  @override
  Future<List<int>?> read() async {
    if (_broken || await _private) return (await _fb()).read();
    try {
      final data = await _readMediaStoreFile('read');
      if (data != null) return data;
    } on MissingPluginException {
      _broken = true;
    } on PlatformException {
      // Fall back to private directory backup.
    }
    return (await _fb()).read();
  }

  @override
  Future<bool> exists() async {
    if (_broken || await _private) return (await _fb()).exists();
    try {
      if (await _channel.invokeMethod<bool>('exists') == true) return true;
    } on MissingPluginException {
      _broken = true;
    } on PlatformException {
      // Fall back to private directory backup.
    }
    return (await _fb()).exists();
  }
}

const _channel = MethodChannel('paradise/backup');

Future<Directory> _privateBackupDir() async =>
    Directory('${(await getApplicationDocumentsDirectory()).path}/backup');

Future<void> _writeAtomically(
    Directory dir, String name, Future<File> Function(File) write) async {
  await dir.create(recursive: true);
  final staging = await dir.createTemp('.paradise-stage-');
  try {
    final temp = await write(File('${staging.path}/$name'));
    await temp.rename('${dir.path}/$name');
  } finally {
    await _deleteQuietly(staging, recursive: true);
  }
}

Future<void> _deleteQuietly(FileSystemEntity entry,
    {bool recursive = false}) async {
  try {
    await entry.delete(recursive: recursive);
  } on FileSystemException {
    // Best-effort cleanup of staging/temp entry.
  }
}

Future<Uint8List?> _readFile(File file) async {
  try {
    final bytes = await file.readAsBytes();
    return bytes.isEmpty ? null : bytes;
  } on FileSystemException {
    return null;
  }
}

/// Android streams each read to a unique cache file and transfers ownership.
Future<Uint8List?> _readMediaStoreFile(String method) async {
  final path = await _channel.invokeMethod<String>(method);
  if (path == null) return null;
  final file = File(path);
  try {
    return await _readFile(file);
  } finally {
    await _deleteQuietly(file);
  }
}

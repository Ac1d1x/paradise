import 'dart:io';

import 'package:flutter/services.dart';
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

  /// The last backed-up Store revision in this process, not a persisted hash.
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

/// Backward compatible alias for the staged MediaStore/directory writer.
const autoBackupName = autoBackupFileName;

/// Dated remote copies (PR #15) have independent retention from the local
/// fixed-name automatic backup.
String remoteBackupFileName(DateTime at) {
  String p(int v) => v.toString().padLeft(2, '0');
  return 'paradise-${at.year}${p(at.month)}${p(at.day)}.$autoBackupExt';
}

/// The private fallback copy of the full snapshot. It lives under the
/// documents directory, which is exactly why [FullBackup.isBackupArtifact]
/// folds it back out of every zip it builds.
const fullBackupName = 'paradise_full.zip';
const autoBackupLegacyJson = 'paradise_autobackup.json';
const autoBackupPrefix = 'paradise_autobackup-';
const autoBackupExt = 'zip';

/// Name produced by older builds; still accepted when reading old backups.
String legacyAutoBackupFileName(DateTime at) {
  String p(int v) => v.toString().padLeft(2, '0');
  final s =
      '${at.year}${p(at.month)}${p(at.day)}-${p(at.hour)}${p(at.minute)}${p(at.second)}';
  return '$autoBackupPrefix$s.$autoBackupExt';
}

final _legacyZipName = RegExp(r'^paradise_autobackup-\d{8}-\d{6}\.zip$');

class DirBackupSink implements BackupSink {
  DirBackupSink(this.dir);

  final Directory dir;

  Future<List<File>> _oldArchives() async {
    final files = <File>[];
    try {
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is File &&
            _legacyZipName.hasMatch(entry.uri.pathSegments.last))
          files.add(entry);
      }
    } on FileSystemException {
      // The directory may not exist yet or may not be listable.
    }
    return files..sort((first, second) => second.path.compareTo(first.path));
  }

  Stream<File> _candidates() async* {
    yield File('${dir.path}/$autoBackupName');
    for (final old in await _oldArchives()) {
      yield old;
    }
    yield File('${dir.path}/$autoBackupLegacyJson');
  }

  @override
  Future<void> write(List<int> bytes) async {
    await _writeAtomically(
        dir, autoBackupName, (temp) => temp.writeAsBytes(bytes, flush: true));
    for (final old in await _oldArchives()) {
      await _deleteQuietly(old);
    }
  }

  @override
  Future<List<int>?> read() async {
    await for (final file in _candidates()) {
      final bytes = await _readFile(file);
      if (bytes != null) return bytes;
    }
    return null;
  }

  @override
  Future<bool> exists() async {
    await for (final file in _candidates()) {
      if (await file.exists()) return true;
    }
    return false;
  }
}

/// MediaStore-backed sink (Android). A backup that only lives in app-private
/// storage dies with the app, which is the failure the auto backup exists to
/// prevent; Downloads via MediaStore is the one place a modern Android app can
/// write without storage permission that outlives an uninstall. Any channel
/// failure drops to the private directory sink: a fragile private backup still
/// beats none.
class MediaStoreBackupSink implements BackupSink {
  BackupSink? _fallback;
  bool _broken = false;

  Future<BackupSink> _fb() async =>
      _fallback ??= DirBackupSink(await _privateBackupDir());

  @override
  Future<void> write(List<int> bytes) async {
    if (_broken) return (await _fb()).write(bytes);
    Directory? staging;
    try {
      final tmp = await getTemporaryDirectory();
      await tmp.create(recursive: true);
      staging = await tmp.createTemp('paradise-backup-');
      final file = await File('${staging.path}/$autoBackupName')
          .writeAsBytes(bytes, flush: true);
      await _channel.invokeMethod<void>('write', {'path': file.path});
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
  }

  @override
  Future<List<int>?> read() async {
    if (_broken) return (await _fb()).read();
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
    if (_broken) return (await _fb()).exists();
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

/// Where the full zip backup lands. Same two shapes as [BackupSink]: the
/// MediaStore one survives an uninstall, the directory one is the fallback
/// and the test seam.
///
/// Writes take a file, never bytes: the snapshot is the whole data directory
/// and can run to hundreds of megabytes. A `ByteArray` over a MethodChannel
/// is capped by the Binder transaction size and marshalling it twice (into
/// the channel, out again into the stream) is seconds of frozen UI on the
/// way. Passing a path and streaming the file costs one small map.
abstract class FullBackupSink {
  Future<void> writeFile(File file);
  Future<Uint8List?> read();
  Future<bool> exists();
}

class DirFullBackupSink implements FullBackupSink {
  DirFullBackupSink(this.dir);

  final Directory dir;

  File get _file => File('${dir.path}/$fullBackupName');

  @override
  Future<void> writeFile(File file) =>
      _writeAtomically(dir, fullBackupName, (temp) => file.copy(temp.path));

  @override
  Future<Uint8List?> read() => _readFile(_file);

  @override
  Future<bool> exists() => _file.exists();
}

class MediaStoreFullBackupSink implements FullBackupSink {
  FullBackupSink? _fallback;
  bool _broken = false;

  Future<FullBackupSink> _fb() async =>
      _fallback ??= DirFullBackupSink(await _privateBackupDir());

  @override
  Future<void> writeFile(File file) async {
    if (_broken) return (await _fb()).writeFile(file);
    try {
      await _channel.invokeMethod<void>('writeFull', {'path': file.path});
    } on MissingPluginException {
      _broken = true;
      return (await _fb()).writeFile(file);
    } on PlatformException {
      return (await _fb()).writeFile(file);
    }
  }

  @override
  Future<Uint8List?> read() async {
    if (_broken) return (await _fb()).read();
    try {
      final data = await _readMediaStoreFile('readFull');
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
    if (_broken) return (await _fb()).exists();
    try {
      if (await _channel.invokeMethod<bool>('existsFull') == true) return true;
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

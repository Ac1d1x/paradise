import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show getDatabasesPath;

import 'auto_backup.dart' show autoBackupLegacyJson;

/// The full backup: the entire data directory as one zip.
///
/// The JSON auto backup is a curated document that imports record by record.
/// This is the other end of the trade: a byte for byte snapshot of everything
/// the app owns — chat database (including rows the JSON exporter does not
/// know about yet), persona cards, humanize state, workspace files, avatars,
/// stickers, wallpapers — plus a dump of SharedPreferences, which is where
/// the provider configuration and the API keys actually live. Restoring it
/// puts the files back and restarts the app on top of them, so nothing has to
/// translate between formats.
///
/// The Linux environment is deliberately not part of the snapshot. It is a
/// multi-gigabyte tree that the bundled archive can rebuild, and restoring an
/// old rootfs over the current one would only make the installer replace it
/// again.
///
/// Zip layout:
///   _prefs.json       every SharedPreferences entry (contains the API keys)
///   docs/<rel>        the whole documents directory, relative paths kept
///   db/paradise.db    the chat database, plus -wal / -shm when present
class FullBackup {
  static const prefsEntry = '_prefs.json';
  static const dbPrefix = 'db/';
  static const docsPrefix = 'docs/';
  static const dbNames = ['paradise.db', 'paradise.db-wal', 'paradise.db-shm'];

  /// Relative paths whose bytes are themselves backups.
  ///
  /// The walk folds none of them into the snapshot. The private fallback
  /// json duplicates what the curated archive carries, and the full zip of
  /// the previous tick is the dangerous one: without this rule every
  /// snapshot is the previous snapshot plus the day's changes, so the file
  /// grows without bound and each tick re-zips a megabyte count that
  /// compounds every time.
  static bool isBackupArtifact(String rel) {
    final norm = rel.replaceAll('\\', '/');
    if (norm == 'backup/$autoBackupLegacyJson') return true;
    final base = p.basename(norm);
    return base.endsWith('.zip') &&
        (base.startsWith('paradise_full') ||
            base.startsWith('paradise_autobackup'));
  }

  /// Top-level paths that are never written into or read out of a snapshot.
  ///
  /// The boundary matters: `environment` itself and everything below it are
  /// excluded, while a user file named `environment-notes.txt` is not.
  static bool isExcluded(String rel) {
    final norm = rel.replaceAll('\\', '/');
    return norm == 'environment' || norm.startsWith('environment/');
  }

  /// The databases directory as a path. Lives here rather than at the call
  /// site because this library already depends on sqflite and the store's
  /// part files deliberately do not.
  static Future<String> dbDirPath() async => await getDatabasesPath();

  /// Streams the snapshot to a file and returns it.
  ///
  /// The build never holds more than one file in memory, because the whole
  /// data directory is the input: a user with a workspace environment
  /// installed owns gigabytes there, and `readAsBytes` per entry plus an
  /// in-memory `Archive` is a heap the process cannot afford on a phone.
  /// The caller owns the returned file and deletes it once the sink has
  /// taken its copy.
  static Future<File> buildToFile({
    Directory? docs,
    Directory? dbDir,
    SharedPreferences? sp,
    Map<String, Object?>? prefs,
    Directory? tmp,
    String? outPath,
  }) async {
    docs ??= await getApplicationDocumentsDirectory();
    dbDir ??= Directory(await getDatabasesPath());
    if (sp == null && prefs == null) sp = await SharedPreferences.getInstance();
    prefs ??= {for (final k in sp!.getKeys()) k: sp.get(k)};
    tmp ??= await getTemporaryDirectory();
    await tmp.create(recursive: true);

    final out = File(outPath ??
        p.join(tmp.path,
            'paradise_full-${DateTime.now().microsecondsSinceEpoch}.zip'));
    if (await out.exists()) await out.delete();

    final encoder = ZipFileEncoder();
    encoder.create(out.path);
    try {
      encoder.addArchiveFile(
          ArchiveFile.bytes(prefsEntry, utf8.encode(jsonEncode(prefs))));
      if (await docs.exists()) {
        await for (final entity
            in docs.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final rel =
              p.relative(entity.path, from: docs.path).replaceAll('\\', '/');
          if (isBackupArtifact(rel) || isExcluded(rel)) continue;
          await encoder.addFile(entity, '$docsPrefix$rel');
        }
      }
      for (final name in dbNames) {
        final file = File(p.join(dbDir.path, name));
        if (await file.exists())
          await encoder.addFile(file, '$dbPrefix$name', 0);
      }
    } finally {
      await encoder.close();
    }
    return out;
  }

  /// Writes the zip back onto disk and returns how many files landed.
  /// [docs], [dbDir] and [sp] are test seams; production callers pass nothing.
  static Future<int> restore(Uint8List zip,
      {Directory? docs, Directory? dbDir, SharedPreferences? sp}) async {
    docs ??= await getApplicationDocumentsDirectory();
    dbDir ??= Directory(await getDatabasesPath());
    sp ??= await SharedPreferences.getInstance();
    final (n, prefs) = await compute(_restoreFullBackupFiles,
        (zip: zip, docs: docs.path, dbDir: dbDir.path));

    if (prefs != null) {
      // exact restore: keys the backup never heard of belong to a different
      // life of the install and go away, otherwise a half restored state
      // masquerades as a clean one
      for (final k in sp.getKeys().toList()) {
        if (!prefs.containsKey(k)) await sp.remove(k);
      }
      for (final e in prefs.entries) {
        final v = e.value;
        if (v is String) {
          await sp.setString(e.key, v);
        } else if (v is int) {
          await sp.setInt(e.key, v);
        } else if (v is double) {
          await sp.setDouble(e.key, v);
        } else if (v is bool) {
          await sp.setBool(e.key, v);
        } else if (v is List) {
          await sp.setStringList(e.key, [for (final x in v) '$x']);
        }
      }
    }
    return n;
  }
}

Future<(int, Map<String, dynamic>?)> _restoreFullBackupFiles(
  ({Uint8List zip, String docs, String dbDir}) job,
) async {
  final archive = ZipDecoder().decodeBytes(job.zip);
  final documents = <String, ArchiveFile>{};
  final db = <String, ArchiveFile>{};
  Map<String, dynamic>? prefs;
  for (final entry in archive.files) {
    if (!entry.isFile || entry.isSymbolicLink) continue;
    final name = entry.name.replaceAll('\\', '/');
    if (name == FullBackup.prefsEntry) {
      final decoded = jsonDecode(utf8.decode(_fullEntryBytes(entry)));
      if (decoded is! Map<String, dynamic>)
        throw const FormatException('Invalid preferences in the full backup.');
      prefs = decoded;
    } else if (name.startsWith(FullBackup.dbPrefix)) {
      final rel = name.substring(FullBackup.dbPrefix.length);
      if (FullBackup.dbNames.contains(rel)) db[rel] = entry;
    } else if (name.startsWith(FullBackup.docsPrefix)) {
      final rel = name.substring(FullBackup.docsPrefix.length);
      if (_isSafeDocsPath(rel) && !FullBackup.isExcluded(rel)) {
        documents[rel] = entry;
      }
    }
  }

  final database = <String, Uint8List>{};
  if (db.containsKey(FullBackup.dbNames.first)) {
    for (final entry in db.entries) {
      database[entry.key] = _fullEntryBytes(entry.value);
    }
  }

  var count = 0;
  for (final entry in documents.entries) {
    if (await _containsSymlink(job.docs, entry.key)) continue;
    final target = File(p.join(job.docs, entry.key));
    await target.parent.create(recursive: true);
    await target.writeAsBytes(_fullEntryBytes(entry.value), flush: true);
    entry.value.closeSync();
    count++;
  }

  if (database.isNotEmpty) {
    await Directory(job.dbDir).create(recursive: true);
    for (final name in FullBackup.dbNames) {
      final type = await FileSystemEntity.type(p.join(job.dbDir, name),
          followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw const FileSystemException('Unsafe database restore path.');
      }
    }
    for (final name in FullBackup.dbNames) {
      final old = File(p.join(job.dbDir, name));
      if (await old.exists()) await old.delete();
    }
    for (final entry in database.entries) {
      await File(p.join(job.dbDir, entry.key))
          .writeAsBytes(entry.value, flush: true);
      count++;
    }
  }
  return (count, prefs);
}

Uint8List _fullEntryBytes(ArchiveFile entry) {
  final bytes = entry.content;
  if (bytes.length != entry.size ||
      (entry.crc32 != null && getCrc32(bytes) != entry.crc32)) {
    throw FormatException('Damaged file ${entry.name} in the full backup.');
  }
  return bytes;
}

bool _isSafeDocsPath(String rel) {
  if (rel.contains(':') || rel.contains('\u0000')) return false;
  return rel.split('/').every((part) =>
      part.isNotEmpty &&
      part != '.' &&
      part != '..' &&
      (!Platform.isWindows ||
          (!part.endsWith(' ') &&
              !part.endsWith('.') &&
              !_windowsReservedName.hasMatch(part))));
}

final _windowsReservedName = RegExp(
    r'^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(?:\.|$)',
    caseSensitive: false);

Future<bool> _containsSymlink(String root, String rel) async {
  var path = root;
  for (final part in rel.split('/')) {
    path = p.join(path, part);
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.link) return true;
    if (type == FileSystemEntityType.notFound) return false;
  }
  return false;
}

/// What a worker isolate needs to build a snapshot: plain paths and a prefs
/// dump, because neither the Store nor SharedPreferences crosses an isolate
/// boundary (and must not: the worker runs while the UI keeps touching the
/// store).
class FullBackupJob {
  const FullBackupJob({
    required this.docsPath,
    required this.dbDirPath,
    required this.tmpPath,
    required this.prefs,
  });

  final String docsPath;
  final String dbDirPath;
  final String tmpPath;
  final Map<String, Object?> prefs;
}

/// [compute] entry point for the full snapshot.
///
/// Returns null on any failure: a snapshot that could not be built is a
/// warning, never a reason to take the backup schedule down. The half
/// written zip is removed here because the caller never received a handle.
Future<File?> runFullBackupJob(FullBackupJob job) async {
  File? out;
  try {
    out = File(p.join(job.tmpPath,
        'paradise_full-${DateTime.now().microsecondsSinceEpoch}.zip'));
    final f = await FullBackup.buildToFile(
      docs: Directory(job.docsPath),
      dbDir: Directory(job.dbDirPath),
      prefs: job.prefs,
      tmp: Directory(job.tmpPath),
      outPath: out.path,
    );
    return f;
  } catch (_) {
    try {
      if (out != null && await out.exists()) await out.delete();
    } catch (_) {}
    return null;
  }
}

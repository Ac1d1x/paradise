import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'backup.dart';

const backupArchiveKind = 'paradise.backup';
const backupArchiveVersion = 2;
const backupAssetBudget = 200 * 1024 * 1024;

const _manifestName = 'manifest.json';
const _legacyDocumentName = 'backup.json';
const _legacyAssetsName = 'assets.json';
const _filesPrefix = 'files/';
const _maxArchiveBytes = 256 * 1024 * 1024;
const _maxExpandedBytes = 300 * 1024 * 1024;
const _maxEntries = 10000;
const _maxManifestBytes = 4 * 1024 * 1024;
const _maxSectionBytes = 64 * 1024 * 1024;

final _assetEntry = RegExp(r'^files/[0-9a-f]{12}_[A-Za-z0-9._-]+$');
final _legacyAssetEntry = RegExp(r'^files/[A-Za-z0-9._-]+$');
final _chatEntry = RegExp(r'^chats/[A-Za-z0-9_-]+\.json$');
final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

bool looksLikeZip(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4b &&
    ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
        (bytes[2] == 0x05 && bytes[3] == 0x06));

/// Lossless encoding, so distinct IDs never collide after sanitizing.
String safeChatFileName(String id) =>
    'id_${base64Url.encode(utf8.encode(id)).replaceAll('=', '')}';

String safeBackupAssetName(String path) {
  final name = path.replaceAll('\\', '/').split('/').last;
  final clean = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  if (clean.isEmpty) return 'asset';
  return clean.length <= 160 ? clean : clean.substring(clean.length - 160);
}

class BackupArchiveAsset {
  BackupArchiveAsset({required String name, required this.bytes})
      : sha = sha256.convert(bytes).toString(),
        _name = safeBackupAssetName(name);

  final Uint8List bytes;
  final String sha;
  final String _name;

  String get path => '$_filesPrefix${sha.substring(0, 12)}_$_name';
}

/// Decoded sections and validated files. Asset keys are ZIP paths in v2 and
/// original device paths in a legacy ZIP.
class ParsedBackupArchive {
  ParsedBackupArchive({
    required this.document,
    this.assets = const {},
    this.missing = const [],
    this.warnings = const [],
  });

  final BackupDoc document;
  final Map<String, Uint8List> assets;
  final List<String> missing;
  final List<String> warnings;
}

Uint8List buildJsonBackupArchive({
  required BackupDoc document,
  Iterable<BackupArchiveAsset> assets = const [],
  List<String> missing = const [],
}) {
  final archive = Archive();
  var expanded = 0;
  void add(ArchiveFile entry) {
    if (archive.find(entry.name) != null) {
      throw StateError('Duplicate backup entry: ${entry.name}');
    }
    expanded += entry.size;
    if (archive.length >= _maxEntries || expanded > _maxExpandedBytes) {
      throw StateError('The backup archive is too large.');
    }
    archive.addFile(entry);
  }

  void addJson(String name, Object value, {int limit = _maxSectionBytes}) {
    final bytes = utf8.encode(jsonEncode(value));
    if (bytes.length > limit)
      throw StateError('Backup section $name is too large.');
    add(ArchiveFile.bytes(name, bytes));
  }

  final files = <Map<String, Object>>[];
  var assetBytes = 0;
  for (final asset in assets) {
    assetBytes += asset.bytes.length;
    if (assetBytes > backupAssetBudget)
      throw StateError('Backup attachments are too large.');
    files.add(
        {'path': asset.path, 'size': asset.bytes.length, 'sha': asset.sha});
    add(ArchiveFile.noCompress(asset.path, asset.bytes.length, asset.bytes));
  }
  addJson(
      _manifestName,
      {
        'kind': backupArchiveKind,
        'version': backupArchiveVersion,
        'app': document.appVersion,
        'exportedAt':
            (document.exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
        'files': files,
        'missing': missing,
      },
      limit: _maxManifestBytes);
  for (final chat in document.chats) {
    final id = chat['id'];
    if (id is! String || id.isEmpty)
      throw StateError('Cannot export a chat without an ID.');
    addJson('chats/${safeChatFileName(id)}.json', chat);
  }
  addJson('personas.json', {'items': document.personas});
  addJson('settings.json', document.settings);
  if (document.ai case final ai?) addJson('ai.json', ai);
  if (document.stickers case final stickers?)
    addJson('stickers.json', stickers);
  if (document.memory case final memory?) addJson('memory.json', memory);
  final human = {
    if (document.human case final settings?)
      'settings': {
        for (final entry in settings.entries)
          if (entry.key != 'mcp') entry.key: entry.value,
      },
    if (document.tasks case final tasks?) 'tasks': tasks,
    if (document.wallet case final wallet?) 'wallet': wallet,
    if (document.speech case final speech?) 'speech': speech,
  };
  if (human.isNotEmpty) addJson('human.json', human);

  final bytes = ZipEncoder().encodeBytes(archive);
  if (bytes.length > _maxArchiveBytes)
    throw StateError('The backup archive is too large.');
  return bytes;
}

/// Checks the ZIP directory without opening any entry contents.
bool hasV2Manifest(List<int> bytes) {
  if (!looksLikeZip(bytes)) return false;
  try {
    return _zipEntries(bytes).containsKey(_manifestName);
  } on FormatException {
    return false;
  }
}

/// Reads just the timestamp document, without expanding or checking any chat
/// or attachment entry. Invalid and unsupported backups have no preview date.
DateTime? readBackupExportedAt(List<int> bytes) {
  try {
    if (!looksLikeZip(bytes)) {
      return readLegacyBackupExportedAt(_plainJson(bytes));
    }
    final entries = _zipEntries(bytes);
    if (entries.containsKey(_manifestName)) {
      return _readManifest(entries).exportedAt;
    }
    return readLegacyBackupExportedAt(_legacyJson(entries));
  } on FormatException {
    return null;
  }
}

/// Reads v2, a legacy backup.json ZIP, or a v1 JSON document. No files or
/// Store state are modified while decoding or validating the archive.
ParsedBackupArchive parseJsonBackupArchive(List<int> bytes) {
  if (!looksLikeZip(bytes)) {
    return ParsedBackupArchive(document: parseBackup(_plainJson(bytes)));
  }
  final entries = _zipEntries(bytes);
  var expanded = 0;
  for (final entry in entries.values) {
    if (!_isSafeEntry(entry.filename) || _isSymbolicLink(entry)) {
      throw const FormatException(
          'The backup archive contains an unsafe path.');
    }
    expanded += entry.uncompressedSize;
    if (entry.uncompressedSize < 0 || expanded > _maxExpandedBytes) {
      throw const FormatException('The backup archive is too large.');
    }
  }
  if (!entries.containsKey(_manifestName)) return _parseLegacyZip(entries);

  final (manifest: manifest, exportedAt: exportedAt) = _readManifest(entries);
  final settings = _readObject(entries['settings.json'], 'settings.json');
  final personas =
      _readObject(entries['personas.json'], 'personas.json')['items'];
  if (personas is! List) throw const FormatException('Invalid personas.json.');
  Map<String, dynamic>? section(String name) {
    final entry = entries[name];
    return entry == null ? null : _readObject(entry, name);
  }

  final chats = <Map<String, dynamic>>[];
  final warnings = <String>[];
  for (final entry in entries.entries) {
    if (!_chatEntry.hasMatch(entry.key)) continue;
    try {
      chats.add(_readObject(entry.value, entry.key));
    } on FormatException {
      warnings.add('chat ${entry.key}, could not be read');
    }
  }

  final human = section('human.json');
  final document = BackupDoc(
    version: backupArchiveVersion,
    appVersion: manifest['app'] is String ? manifest['app'] as String : '',
    exportedAt: exportedAt,
    chats: chats,
    personas: [
      for (final row in personas)
        if (row is Map<String, dynamic>) row
    ],
    settings: settings,
    ai: section('ai.json'),
    human: _object(human?['settings']),
    tasks: human?['tasks'] is List ? human!['tasks'] as List : null,
    wallet: _object(human?['wallet']),
    speech: _object(human?['speech']),
    stickers: section('stickers.json'),
    memory: section('memory.json'),
  );

  final assets = <String, Uint8List>{};
  final listed = <String>{};
  var bytesListed = 0;
  final files = manifest['files'];
  if (files is! List)
    throw const FormatException('The asset manifest is unreadable.');
  for (final row in files) {
    final path = row is Map ? row['path'] : null;
    final sha = row is Map ? row['sha'] : null;
    final size = row is Map ? row['size'] : null;
    if (path is! String ||
        !_assetEntry.hasMatch(path) ||
        sha is! String ||
        !_sha256Hex.hasMatch(sha) ||
        !path.startsWith('$_filesPrefix${sha.substring(0, 12)}_') ||
        size is! int ||
        size < 0 ||
        !listed.add(path)) {
      throw const FormatException(
          'The asset manifest contains an invalid or duplicate file.');
    }
    if (size > backupAssetBudget - bytesListed)
      throw const FormatException('Backup attachments are too large.');
    bytesListed += size;
    final entry = entries[path];
    if (entry == null) {
      warnings.add('file $path, listed but not in the archive');
      continue;
    }
    try {
      final data = _readEntry(entry, limit: size);
      if (data.length == size && sha256.convert(data).toString() == sha) {
        assets[path] = data;
        continue;
      }
    } on FormatException {
      // A damaged attachment need not cost the user their other data.
    }
    warnings.add('file $path, damaged in transit');
  }
  for (final path in entries.keys) {
    if (path != _filesPrefix &&
        path.startsWith(_filesPrefix) &&
        !listed.contains(path)) {
      warnings.add('file $path, in the archive but not listed');
    }
  }
  final missing = manifest['missing'];
  return ParsedBackupArchive(
    document: document,
    assets: assets,
    missing: missing is List ? missing.whereType<String>().toList() : const [],
    warnings: warnings,
  );
}

ParsedBackupArchive _parseLegacyZip(Map<String, ZipFileHeader> entries) {
  final doc = parseBackup(_legacyJson(entries));
  final assets = <String, Uint8List>{};
  final warnings = <String>[];
  final manifest = entries[_legacyAssetsName];
  if (manifest != null) {
    final rows =
        _readJson(manifest, _legacyAssetsName, limit: _maxManifestBytes);
    if (rows is! List)
      throw const FormatException('The legacy asset manifest is unreadable.');
    var remaining = backupAssetBudget;
    for (final row in rows) {
      final orig = row is Map ? row['orig'] : null;
      final path = row is Map ? row['path'] : null;
      if (orig is! String ||
          orig.isEmpty ||
          path is! String ||
          !_legacyAssetEntry.hasMatch(path)) continue;
      final entry = entries[path];
      if (entry == null || assets.containsKey(orig)) continue;
      try {
        final data = _readEntry(entry, limit: remaining);
        remaining -= data.length;
        assets[orig] = data;
      } on FormatException {
        warnings.add('file $path, could not be read');
      }
    }
  }
  return ParsedBackupArchive(document: doc, assets: assets, warnings: warnings);
}

({Map<String, dynamic> manifest, DateTime? exportedAt}) _readManifest(
    Map<String, ZipFileHeader> entries) {
  final manifest = _readObject(entries[_manifestName], _manifestName,
      limit: _maxManifestBytes);
  if (manifest['kind'] != backupArchiveKind)
    throw const FormatException('That is not a Paradise backup.');
  final version = manifest['version'];
  if (version is int && version > backupArchiveVersion) {
    throw FormatException(
        'That backup is version $version. Update the app first.');
  }
  if (version != backupArchiveVersion)
    throw const FormatException('That backup has no readable version.');
  final date = manifest['exportedAt'];
  return (
    manifest: manifest,
    exportedAt: date is String ? DateTime.tryParse(date) : null
  );
}

String _plainJson(List<int> bytes) {
  if (bytes.length > _maxArchiveBytes)
    throw const FormatException('That backup is too large.');
  return utf8.decode(bytes, allowMalformed: true);
}

String _legacyJson(Map<String, ZipFileHeader> entries) {
  final entry = entries[_legacyDocumentName];
  if (entry == null)
    throw const FormatException('That ZIP is not a supported Paradise backup.');
  return utf8.decode(_readEntry(entry, limit: _maxArchiveBytes),
      allowMalformed: true);
}

Map<String, dynamic>? _object(Object? value) =>
    value is Map<String, dynamic> ? value : null;

Map<String, dynamic> _readObject(ZipFileHeader? entry, String name,
        {int limit = _maxSectionBytes}) =>
    _object(_readJson(entry, name, limit: limit)) ??
    (throw FormatException('Invalid $name.'));

Object? _readJson(ZipFileHeader? entry, String name, {required int limit}) {
  if (entry == null)
    throw FormatException('The backup does not contain $name.');
  try {
    return jsonDecode(utf8.decode(_readEntry(entry, limit: limit)));
  } on FormatException {
    throw FormatException('Could not read $name.');
  }
}

Map<String, ZipFileHeader> _zipEntries(List<int> bytes) {
  if (bytes.length > _maxArchiveBytes)
    throw const FormatException('That backup archive is too large.');
  final directory = ZipDirectory();
  try {
    directory.read(InputMemoryStream(bytes));
  } catch (_) {
    throw const FormatException('That file is not a readable ZIP archive.');
  }
  if (directory.filePosition < 0 ||
      directory.fileHeaders.length != directory.totalCentralDirectoryEntries) {
    throw const FormatException('That file is not a readable ZIP archive.');
  }
  if (directory.fileHeaders.length > _maxEntries)
    throw const FormatException('Too many files in the backup archive.');
  final entries = {
    for (final header in directory.fileHeaders) header.filename: header
  };
  if (entries.length != directory.fileHeaders.length)
    throw const FormatException('Duplicate entry in the backup archive.');
  return entries;
}

bool _isSafeEntry(String name) {
  if (name.contains('\\') || name.contains(':') || name.contains('\u0000'))
    return false;
  final path = name.endsWith('/') ? name.substring(0, name.length - 1) : name;
  return path
      .split('/')
      .every((part) => part.isNotEmpty && part != '..' && part != '.');
}

bool _isSymbolicLink(ZipFileHeader entry) =>
    (entry.externalFileAttributes >> 16) & 0xf000 == 0xa000;

Uint8List _readEntry(ZipFileHeader entry, {required int limit}) {
  final file = entry.file;
  final size = entry.uncompressedSize;
  if (file == null ||
      file.filename != entry.filename ||
      entry.filename.endsWith('/') ||
      _isSymbolicLink(entry) ||
      file.flags & 1 != 0 ||
      size < 0 ||
      size > limit ||
      !const [ZipFile.zipCompressionStore, ZipFile.zipCompressionDeflate]
          .contains(entry.compressionMethod)) {
    throw FormatException('Invalid backup entry ${entry.filename}.');
  }
  try {
    final raw = file.getStream(decompress: false).toUint8List();
    var data = raw;
    if (entry.compressionMethod == ZipFile.zipCompressionDeflate) {
      final output = _BoundedEntry(size);
      io.ZLibDecoder(raw: true)
          .startChunkedConversion(output)
          .addSlice(raw, 0, raw.length, true);
      data = output.bytes.takeBytes();
    }
    if (data.length == size && getCrc32(data) == entry.crc32) return data;
  } catch (_) {
    // Treat malformed compression and checksum mismatches alike.
  }
  throw FormatException('Damaged backup entry ${entry.filename}.');
}

class _BoundedEntry extends ByteConversionSink {
  _BoundedEntry(this.limit);

  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > limit)
      throw const FormatException('ZIP entry exceeds its declared size.');
    bytes.add(chunk);
  }

  @override
  void close() {}
}

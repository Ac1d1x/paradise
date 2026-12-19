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
const _filesPrefix = 'files/';
const _skillsPrefix = 'skills/';
const _maxArchiveBytes = 256 * 1024 * 1024;
const _maxExpandedBytes = 300 * 1024 * 1024;
const _maxEntries = 10000;
const _maxManifestBytes = 4 * 1024 * 1024;
const backupSectionLimit = 64 * 1024 * 1024;

final _assetEntry = RegExp(r'^files/[0-9a-f]{12}_[A-Za-z0-9._-]+$');
final _chatEntry = RegExp(r'^chats/[A-Za-z0-9_-]+\.json$');
final _skillIdRe = RegExp(r'^[A-Za-z0-9._-]+$');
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

/// Decoded v2 sections, validated attachment files, and skill file trees.
class ParsedBackupArchive {
  ParsedBackupArchive({
    required this.document,
    this.assets = const {},
    this.skillFiles = const {},
    this.missing = const [],
    this.warnings = const [],
  });

  final BackupDoc document;
  final Map<String, Uint8List> assets;
  final Map<String, Map<String, Uint8List>> skillFiles;
  final List<String> missing;
  final List<String> warnings;
}

Uint8List buildJsonBackupArchive({
  required BackupDoc document,
  Iterable<BackupArchiveAsset> assets = const [],
  Map<String, Map<String, Uint8List>> skillFiles = const {},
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

  void addJson(String name, Object value, {int limit = backupSectionLimit}) {
    final bytes = utf8.encode(jsonEncode(value));
    if (bytes.length > limit) {
      throw StateError('Backup section $name is too large.');
    }
    add(ArchiveFile.bytes(name, bytes));
  }

  final files = <Map<String, Object>>[];
  var assetBytes = 0;
  for (final asset in assets) {
    assetBytes += asset.bytes.length;
    if (assetBytes > backupAssetBudget) {
      throw StateError('Backup attachments are too large.');
    }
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
    limit: _maxManifestBytes,
  );
  for (final chat in document.chats) {
    final id = chat['id'];
    if (id is! String || id.isEmpty) {
      throw StateError('Cannot export a chat without an ID.');
    }
    addJson('chats/${safeChatFileName(id)}.json', chat);
  }
  addJson('personas.json', {'items': document.personas});
  addJson('settings.json', document.settings);
  if (document.ai case final ai?) addJson('ai.json', ai);
  if (document.secretPool case final pools? when pools.isNotEmpty) {
    addJson('secrets.json', {'pools': pools});
  }
  if (document.worldBooks case final wb?) addJson('world_books.json', wb);
  checkSkillFiles(document.skills, skillFiles);
  if (document.skills case final skills?) {
    addJson('skills.json', {
      'items': skills,
      'files': {
        for (final tree in skillFiles.entries)
          for (final file in tree.value.entries)
            '${tree.key}/${file.key}': sha256.convert(file.value).toString(),
      },
    });
    for (final tree in skillFiles.entries) {
      for (final file in tree.value.entries) {
        add(ArchiveFile.bytes(
            '$_skillsPrefix${tree.key}/${file.key}', file.value));
      }
    }
  }
  if (document.stickers case final stickers?) {
    addJson('stickers.json', stickers);
  }
  if (document.recall case final recall?) addJson('recall.json', recall);
  final human = {
    if (document.human case final settings?)
      'settings': {
        for (final entry in settings.entries)
          if (entry.key != 'mcp') entry.key: entry.value,
      },
    if (document.tasks case final tasks?) 'tasks': tasks,
    if (document.speech case final speech?) 'speech': speech,
  };
  if (human.isNotEmpty) addJson('human.json', human);

  final bytes = ZipEncoder().encodeBytes(archive);
  if (bytes.length > _maxArchiveBytes) {
    throw StateError('The backup archive is too large.');
  }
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

/// Reads just the timestamp from a v2 manifest, without expanding any section
/// or attachment entry. Invalid and unsupported files return null.
DateTime? readBackupExportedAt(List<int> bytes) {
  if (!looksLikeZip(bytes)) return null;
  try {
    final entries = _zipEntries(bytes);
    if (!entries.containsKey(_manifestName)) return null;
    return _readManifest(entries).exportedAt;
  } on FormatException {
    return null;
  }
}

/// Reads a Paradise v2 ZIP archive. No files or Store state are modified while
/// decoding or validating the archive.
ParsedBackupArchive parseJsonBackupArchive(List<int> bytes) {
  if (!looksLikeZip(bytes)) {
    throw const FormatException('That file is not a Paradise backup archive.');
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
  if (!entries.containsKey(_manifestName)) {
    throw const FormatException('That ZIP is not a supported Paradise backup.');
  }

  final (manifest: manifest, exportedAt: exportedAt) = _readManifest(entries);
  final settings = _readObject(entries['settings.json'], 'settings.json');
  final personas =
      _readObject(entries['personas.json'], 'personas.json')['items'];
  if (personas is! List || personas.any((row) => row is! Map<String, dynamic>)) {
    throw const FormatException('Invalid personas.json.');
  }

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
  final secrets = section('secrets.json');
  final skillsSection = section('skills.json');
  List<Map<String, dynamic>>? skillsMeta;
  final skillFiles = <String, Map<String, Uint8List>>{};
  if (skillsSection != null) {
    final items = skillsSection['items'];
    if (items is! List || items.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid skills.json.');
    }
    skillsMeta = items.cast<Map<String, dynamic>>();
  }
  final checksums = skillsSection?['files'];
  if (skillsSection?.containsKey('files') == true && checksums is! Map) {
    throw const FormatException('Invalid skill file list.');
  }
  var count = 0;
  for (final entry in entries.entries) {
    if (!entry.key.startsWith(_skillsPrefix) || entry.key.endsWith('/')) {
      continue;
    }
    final path = entry.key.substring(_skillsPrefix.length);
    final slash = path.indexOf('/');
    if (slash <= 0) throw FormatException('Invalid skill path: $path');
    final data = _readEntry(entry.value, limit: backupSectionLimit);
    if (checksums is Map &&
        checksums[path] != sha256.convert(data).toString()) {
      throw FormatException('Damaged skill file: $path');
    }
    count++;
    skillFiles.putIfAbsent(
        path.substring(0, slash), () => {})[path.substring(slash + 1)] = data;
  }
  if (checksums is Map && count != checksums.length) {
    throw const FormatException('Incomplete skill file list.');
  }
  checkSkillFiles(skillsMeta, skillFiles);

  final document = BackupDoc(
    version: backupArchiveVersion,
    appVersion: manifest['app'] is String ? manifest['app'] as String : '',
    exportedAt: exportedAt,
    chats: chats,
    personas: [
      for (final row in personas)
        if (row is Map<String, dynamic>) row,
    ],
    settings: settings,
    ai: section('ai.json'),
    secretPool: _object(secrets?['pools']),
    worldBooks: section('world_books.json'),
    skills: skillsMeta,
    human: _object(human?['settings']),
    tasks: human?['tasks'] is List ? human!['tasks'] as List : null,
    speech: _object(human?['speech']),
    stickers: section('stickers.json'),
    recall: section('recall.json'),
  );

  final assets = <String, Uint8List>{};
  final listed = <String>{};
  var bytesListed = 0;
  final files = manifest['files'];
  if (files is! List) {
    throw const FormatException('The asset manifest is unreadable.');
  }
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
    if (size > backupAssetBudget - bytesListed) {
      throw const FormatException('Backup attachments are too large.');
    }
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
    skillFiles: skillFiles,
    missing: missing is List ? missing.whereType<String>().toList() : const [],
    warnings: warnings,
  );
}

({Map<String, dynamic> manifest, DateTime? exportedAt}) _readManifest(
    Map<String, ZipFileHeader> entries) {
  final manifest = _readObject(entries[_manifestName], _manifestName,
      limit: _maxManifestBytes);
  if (manifest['kind'] != backupArchiveKind) {
    throw const FormatException('That is not a Paradise backup.');
  }
  final version = manifest['version'];
  if (version is int && version > backupArchiveVersion) {
    throw FormatException(
        'That backup is version $version. Update the app first.');
  }
  if (version != backupArchiveVersion) {
    throw const FormatException('That backup has no readable version.');
  }
  final date = manifest['exportedAt'];
  return (
    manifest: manifest,
    exportedAt: date is String ? DateTime.tryParse(date) : null
  );
}

void checkSkillFiles(List<Map<String, dynamic>>? metadata,
    Map<String, Map<String, Uint8List>> trees) {
  final seen = <String>{};
  for (final row in metadata ?? const <Map<String, dynamic>>[]) {
    final id = row['id'];
    if (id is! String ||
        id.startsWith('.') ||
        !_skillIdRe.hasMatch(id) ||
        !seen.add(id)) {
      throw FormatException('Invalid or duplicate skill: $id');
    }
    final files = trees[id];
    if (files == null ||
        !files.containsKey('SKILL.md') ||
        files.keys.any((path) => path.endsWith('/') || !_isSafeEntry(path))) {
      throw FormatException('Incomplete or invalid skill: $id');
    }
    if (files.values.any((file) => file.length > backupSectionLimit)) {
      throw StateError('Skill file in $id is too large.');
    }
  }
  if (trees.length != seen.length) {
    throw const FormatException('Unlisted skill files.');
  }
}

Map<String, dynamic>? _object(Object? value) =>
    value is Map<String, dynamic> ? value : null;

Map<String, dynamic> _readObject(ZipFileHeader? entry, String name,
        {int limit = backupSectionLimit}) =>
    _object(_readJson(entry, name, limit: limit)) ??
    (throw FormatException('Invalid $name.'));

Object? _readJson(ZipFileHeader? entry, String name, {required int limit}) {
  if (entry == null) {
    throw FormatException('The backup does not contain $name.');
  }
  try {
    return jsonDecode(utf8.decode(_readEntry(entry, limit: limit)));
  } on FormatException {
    throw FormatException('Could not read $name.');
  }
}

Map<String, ZipFileHeader> _zipEntries(List<int> bytes) {
  if (bytes.length > _maxArchiveBytes) {
    throw const FormatException('That backup archive is too large.');
  }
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
  if (directory.fileHeaders.length > _maxEntries) {
    throw const FormatException('Too many files in the backup archive.');
  }
  final entries = {
    for (final header in directory.fileHeaders) header.filename: header
  };
  if (entries.length != directory.fileHeaders.length) {
    throw const FormatException('Duplicate entry in the backup archive.');
  }
  return entries;
}

bool _isSafeEntry(String name) {
  if (name.contains('\\') || name.contains(':') || name.contains('\u0000')) {
    return false;
  }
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
    if (bytes.length + chunk.length > limit) {
      throw const FormatException('ZIP entry exceeds its declared size.');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}

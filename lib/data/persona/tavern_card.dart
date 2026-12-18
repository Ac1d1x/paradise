import 'dart:convert';
import 'dart:io' as io;

import 'package:archive/archive.dart';

import '../models.dart';
import '../world_book/world_book.dart';

class TavernCard {
  const TavernCard(
      {required this.name,
      required this.prompt,
      required this.greeting,
      required this.examples,
      required this.bio,
      this.image,
      this.alternateGreetings = const [],
      this.worldEntries = const [],
      this.paradise = const {}});
  final String name, prompt, greeting, examples, bio;
  final List<int>? image;
  final List<String> alternateGreetings;
  final List<WorldEntry> worldEntries;
  final Map<String, dynamic> paradise;
}

class TavernCardCodec {
  static const _maxBytes = 32 * 1024 * 1024;

  static TavernCard decodeJson(String source,
      {String fallbackName = 'Character'}) {
    final root = jsonDecode(source);
    if (root is! Map) throw const FormatException('Card must be an object');
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : Map<String, dynamic>.from(root);
    final fields = [
      for (final field in _promptLabels.entries)
        if (_string(data[field.key]).trim().isNotEmpty)
          (field.value, _string(data[field.key]).trim()),
    ];
    final prompt = fields.length == 1 && fields.first.$1 == 'Description'
        ? fields.first.$2
        : [for (final field in fields) '${field.$1}\n${field.$2}'].join('\n\n');
    final rawExamples = _string(data['mes_example']);
    final entries = data['character_book'] is Map
        ? _entries(data['character_book']['entries'])
        : <WorldEntry>[];
    final extensions = data['extensions'] is Map
        ? Map<String, dynamic>.from(data['extensions'] as Map)
        : const <String, dynamic>{};
    final paradise = extensions['paradise'] is Map
        ? Map<String, dynamic>.from(extensions['paradise'] as Map)
        : const <String, dynamic>{};
    return TavernCard(
      name: _string(data['name'] ?? root['name']).trim().isEmpty
          ? fallbackName
          : _string(data['name'] ?? root['name']).trim(),
      prompt: prompt,
      greeting: _string(data['first_mes']),
      examples: rawExamples
          .split(RegExp(r'\r?\n'))
          .where((line) => line.trim() != '<START>')
          .join('\n')
          .trim(),
      bio: _string(data['creator_notes']),
      alternateGreetings: [
        for (final item in (data['alternate_greetings'] as List? ?? const []))
          _string(item)
      ],
      worldEntries: entries,
      paradise: paradise,
    );
  }

  static TavernCard decodeBytes(List<int> bytes, {String name = 'Character'}) {
    if (bytes.length > _maxBytes) {
      throw const FormatException('Card is too large');
    }
    if (_isPng(bytes)) return _decodePng(bytes, name);
    if (_isZip(bytes)) return _decodeCharx(bytes, name);
    return decodeJson(utf8.decode(bytes), fallbackName: name);
  }

  static Map<String, dynamic> encodeJson(Persona persona, List<WorldBook> books,
      {bool v3 = true}) {
    final entries = [
      for (final book in books)
        for (final entry in book.entries) _toTavernEntry(entry)
    ];
    final data = <String, dynamic>{
      'name': persona.name,
      'description': persona.prompt,
      'first_mes': persona.greeting,
      'mes_example': persona.examples,
      'creator_notes': persona.bio,
      'character_book': books.isEmpty
          ? null
          : {'name': books.map((b) => b.name).join(', '), 'entries': entries},
      'extensions': {
        'paradise': {
          'emoji': persona.emoji,
          'color': persona.color,
          'proactiveFreq': persona.proactiveFreq.name,
          'memoryAccess': persona.memoryAccess.name
        }
      },
    }..removeWhere((key, value) => value == null);
    return {
      'spec': v3 ? 'chara_card_v3' : 'chara_card_v2',
      'spec_version': v3 ? '3.0' : '2.0',
      'data': data,
    };
  }

  static List<int> encodePng(List<int> png, Map<String, dynamic> card) {
    if (!_isPng(png)) throw const FormatException('Avatar must be PNG');
    final chunks = <List<int>>[];
    var at = 8;
    while (at + 12 <= png.length) {
      final size = _read32(png, at);
      final end = at + 12 + size;
      if (size > _maxBytes || end > png.length) {
        throw const FormatException('Invalid PNG chunk');
      }
      final type = ascii.decode(png.sublist(at + 4, at + 8));
      if (!_hasValidCrc(png, at, size)) {
        throw const FormatException('Invalid PNG checksum');
      }
      if (!['tEXt', 'iTXt'].contains(type) ||
          !['chara', 'ccv3'].contains(_textKey(png, at + 8, size))) {
        chunks.add(png.sublist(at, end));
      }
      if (type == 'IEND') break;
      at = end;
    }
    if (chunks.isEmpty || ascii.decode(chunks.last.sublist(4, 8)) != 'IEND') {
      throw const FormatException('PNG has no IEND');
    }
    chunks.removeLast();
    for (final (key, value) in [('chara', _legacyCard(card)), ('ccv3', card)]) {
      final payload = base64.encode(utf8.encode(jsonEncode(value)));
      final body = [...ascii.encode(key), 0, ...latin1.encode(payload)];
      chunks.add(_pngChunk('tEXt', body));
    }
    chunks.add(_pngChunk('IEND', const []));
    return [...png.sublist(0, 8), ...chunks.expand((chunk) => chunk)];
  }

  static TavernCard _decodePng(List<int> bytes, String fallback) {
    final chunks = <String, String>{};
    var at = 8;
    var foundEnd = false;
    while (at + 12 <= bytes.length) {
      final size = _read32(bytes, at);
      final end = at + size + 12;
      if (size > _maxBytes || end > bytes.length) {
        throw const FormatException('Invalid PNG chunk');
      }
      final type = ascii.decode(bytes.sublist(at + 4, at + 8));
      if (!_hasValidCrc(bytes, at, size)) {
        throw const FormatException('Invalid PNG checksum');
      }
      if (type == 'tEXt') {
        final body = bytes.sublist(at + 8, at + 8 + size);
        final split = body.indexOf(0);
        if (split > 0) {
          chunks[ascii.decode(body.sublist(0, split))] =
              latin1.decode(body.sublist(split + 1));
        }
      } else if (type == 'iTXt') {
        final body = bytes.sublist(at + 8, at + 8 + size);
        final split = body.indexOf(0);
        if (split > 0) {
          final key = ascii.decode(body.sublist(0, split));
          final rest = body.sublist(split + 1);
          final lang = rest.indexOf(0);
          if (lang >= 0 && rest.length >= 5) {
            final trans = rest.indexOf(0, lang + 1);
            final flag = rest[0], method = rest[1];
            final payloadStart = trans + 1;
            if (trans >= 0 && method == 0 && flag <= 1) {
              final payload = rest.sublist(payloadStart);
              final decoded =
                  flag == 0 ? payload : io.ZLibCodec().decoder.convert(payload);
              if (decoded.length > _maxBytes) {
                throw const FormatException('PNG text chunk is too large');
              }
              chunks[key] = utf8.decode(decoded);
            }
          }
        }
      }
      if (type == 'IEND') {
        foundEnd = true;
        break;
      }
      at = end;
    }
    if (!foundEnd) throw const FormatException('PNG has no IEND');
    final raw = chunks['ccv3'] ?? chunks['chara'];
    if (raw == null) {
      throw const FormatException('PNG contains no character data');
    }
    final card =
        decodeJson(utf8.decode(base64.decode(raw)), fallbackName: fallback);
    return TavernCard(
      name: card.name,
      prompt: card.prompt,
      greeting: card.greeting,
      examples: card.examples,
      bio: card.bio,
      alternateGreetings: card.alternateGreetings,
      worldEntries: card.worldEntries,
      paradise: card.paradise,
      image: bytes,
    );
  }

  static TavernCard _decodeCharx(List<int> bytes, String fallback) {
    _validateCharxZip(bytes);
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    if (archive.files.length > 1000) {
      throw const FormatException('Too many CHARX files');
    }
    var expandedBytes = 0;
    ArchiveFile? cardFile;
    final imageFiles = <ArchiveFile>[];
    for (final file in archive.files) {
      final path = file.name.replaceAll('\\', '/');
      if (path.startsWith('/') || path.split('/').contains('..')) {
        throw const FormatException('Unsafe CHARX path');
      }
      if (!file.isFile) continue;
      if (file.size > _maxBytes) {
        throw const FormatException('CHARX file is too large');
      }
      expandedBytes += file.size;
      if (expandedBytes > _maxBytes) {
        throw const FormatException('CHARX archive expands beyond its limit');
      }
      if (path == 'card.json') cardFile = file;
      if (path.toLowerCase().endsWith('.png') ||
          path.toLowerCase().endsWith('.webp')) {
        imageFiles.add(file);
      }
    }
    if (cardFile == null) {
      throw const FormatException('CHARX is missing card.json');
    }
    final json = utf8.decode(cardFile.content as List<int>);
    final document = jsonDecode(json);
    final assetPath = _charxIconPath(document);
    ArchiveFile? iconFile;
    if (assetPath != null) {
      for (final file in imageFiles) {
        final path = file.name.replaceAll('\\', '/');
        if (path == assetPath || path.endsWith('/$assetPath')) {
          iconFile = file;
          break;
        }
      }
    }
    iconFile ??= imageFiles.isEmpty ? null : imageFiles.first;
    if (iconFile == null) {
      throw const FormatException('CHARX is missing card.json or icon');
    }
    final card = decodeJson(json, fallbackName: fallback);
    return TavernCard(
        name: card.name,
        prompt: card.prompt,
        greeting: card.greeting,
        examples: card.examples,
        bio: card.bio,
        alternateGreetings: card.alternateGreetings,
        worldEntries: card.worldEntries,
        paradise: card.paradise,
        image: iconFile.content as List<int>);
  }

  static String? _charxIconPath(dynamic document) {
    if (document is! Map) return null;
    final data = document['data'] is Map ? document['data'] as Map : document;
    final assets = data['assets'];
    if (assets is! List) return null;
    for (final asset in assets) {
      if (asset is! Map || _string(asset['type']).toLowerCase() != 'icon') {
        continue;
      }
      final uri = _string(asset['uri'] ?? asset['path'] ?? asset['name']);
      final normalized = uri.replaceAll('\\', '/');
      return normalized.startsWith('assets/')
          ? normalized.substring('assets/'.length)
          : normalized;
    }
    return null;
  }

  static List<WorldEntry> _entries(dynamic raw) {
    final values = raw is List
        ? raw
        : raw is Map
            ? raw.values.toList()
            : const [];
    return [
      for (var i = 0; i < values.length; i++)
        if (values[i] is Map)
          _entry(Map<String, dynamic>.from(values[i] as Map), i)
    ];
  }

  static WorldEntry _entry(Map<String, dynamic> raw, int index) {
    final ext = raw['extensions'] is Map
        ? Map<String, dynamic>.from(raw['extensions'] as Map)
        : <String, dynamic>{};
    final position = _string(raw['position']).toLowerCase();
    final numericPosition =
        raw['position'] is num ? (raw['position'] as num).toInt() : null;
    final depthPosition = position == 'at_depth' ||
        position == 'atdepth' ||
        (numericPosition != null && numericPosition >= 4);
    final pos = position == 'after_char' || numericPosition == 1
        ? EntryPosition.afterChar
        : position == 'bottom_note' || numericPosition == 3
            ? EntryPosition.bottomNote
            : depthPosition
                ? EntryPosition.atDepth
                : EntryPosition.beforeChar;
    final probability = raw['probability'] is num
        ? (raw['probability'] as num).toDouble() /
            (raw['useProbability'] == true ? 100 : 1)
        : (ext['probability'] as num?)?.toDouble() ?? 1;
    const logicValues = [
      KeyLogic.anySecondary,
      KeyLogic.notAnySecondary,
      KeyLogic.notAllSecondary,
      KeyLogic.allSecondary,
    ];
    final logicIndex = (raw['selectiveLogic'] as num?)?.toInt() ?? 0;
    final roleValue = ext['role'] ?? raw['role'];
    return WorldEntry(
        id: 'tavern_$index',
        comment: _string(raw['comment']),
        content: _string(raw['content']),
        enabled: raw['enabled'] as bool? ?? raw['disable'] != true,
        keys: _strings(raw['keys'] ?? raw['key']),
        secondaryKeys: _strings(raw['secondary_keys'] ?? raw['keysecondary']),
        logic: logicIndex >= 0 && logicIndex < logicValues.length
            ? logicValues[logicIndex]
            : KeyLogic.anySecondary,
        probability: probability.clamp(0.0, 1.0),
        constant: raw['constant'] as bool? ?? false,
        scanDepth: (raw['scan_depth'] as num?)?.toInt() ?? 0,
        position: pos,
        depth: (ext['depth'] as num?)?.toInt() ?? 4,
        role: roleValue is num
            ? switch (roleValue.toInt()) {
                1 => EntryRole.user,
                2 => EntryRole.assistant,
                _ => EntryRole.system
              }
            : EntryRole.of(_string(roleValue)),
        inclusionGroup:
            _string(ext['group'] ?? ext['inclusionGroup'] ?? raw['group']),
        priority: (raw['insertion_order'] as num?)?.toInt() ??
            (raw['order'] as num?)?.toInt() ??
            0);
  }

  static Map<String, dynamic> _toTavernEntry(WorldEntry e) => {
        'keys': e.keys,
        'secondary_keys': e.secondaryKeys,
        'comment': e.comment,
        'content': e.content,
        'constant': e.constant,
        'enabled': e.enabled,
        'insertion_order': e.priority,
        'position': switch (e.position) {
          EntryPosition.beforeChar => 'before_char',
          EntryPosition.afterChar => 'after_char',
          EntryPosition.bottomNote => 'bottom_note',
          EntryPosition.atDepth => 'at_depth'
        },
        'selectiveLogic': switch (e.logic) {
          KeyLogic.anySecondary => 0,
          KeyLogic.notAnySecondary => 1,
          KeyLogic.notAllSecondary => 2,
          KeyLogic.allSecondary => 3,
        },
        'selective': e.secondaryKeys.isNotEmpty,
        'caseSensitive': e.caseSensitive,
        'matchWholeWords': e.matchWholeWords,
        'useRegex': e.useRegex,
        'scan_depth': e.scanDepth,
        'groupWeight': e.groupWeight,
        'role': switch (e.role) {
          EntryRole.system => 0,
          EntryRole.user => 1,
          EntryRole.assistant => 2,
        },
        'extensions': {
          'depth': e.depth,
          'role': e.role.name,
          'probability': e.probability,
          'group': e.inclusionGroup
        }
      };

  static Map<String, dynamic> _legacyCard(Map<String, dynamic> card) {
    final data = card['data'] as Map<String, dynamic>;
    return {'spec': 'chara_card_v2', 'spec_version': '2.0', 'data': data};
  }

  static String _string(dynamic value) => value is String ? value : '';
  static List<String> _strings(dynamic value) => value is List
      ? [
          for (final item in value)
            if (_string(item).trim().isNotEmpty) _string(item).trim()
        ]
      : [];
  static const _promptLabels = {
    'description': 'Description',
    'personality': 'Personality',
    'scenario': 'Scenario',
    'system_prompt': 'System prompt',
    'post_history_instructions': 'Post-history instructions',
  };
  static bool _isPng(List<int> b) =>
      b.length >= 8 &&
      const [137, 80, 78, 71, 13, 10, 26, 10]
          .indexed
          .every((e) => b[e.$1] == e.$2);
  static bool _isZip(List<int> b) =>
      b.length >= 4 && b[0] == 0x50 && b[1] == 0x4b;

  static void _validateCharxZip(List<int> bytes) {
    final first = bytes.length > 65557 ? bytes.length - 65557 : 0;
    var end = -1;
    for (var i = bytes.length - 22; i >= first; i--) {
      if (_readLittle32(bytes, i) == 0x06054b50) {
        end = i;
        break;
      }
    }
    if (end < 0) throw const FormatException('Invalid CHARX directory');
    final count = _readLittle16(bytes, end + 10);
    final directorySize = _readLittle32(bytes, end + 12);
    final directoryAt = _readLittle32(bytes, end + 16);
    if (count > 1000 || directoryAt + directorySize > end) {
      throw const FormatException('Invalid CHARX directory');
    }
    var at = directoryAt;
    var expandedSize = 0;
    for (var index = 0; index < count; index++) {
      if (at + 46 > end || _readLittle32(bytes, at) != 0x02014b50) {
        throw const FormatException('Invalid CHARX entry');
      }
      final fileSize = _readLittle32(bytes, at + 24);
      final nameLength = _readLittle16(bytes, at + 28);
      final extraLength = _readLittle16(bytes, at + 30);
      final commentLength = _readLittle16(bytes, at + 32);
      final next = at + 46 + nameLength + extraLength + commentLength;
      if (next > end || fileSize == 0xffffffff) {
        throw const FormatException('Invalid CHARX entry');
      }
      final path = utf8
          .decode(bytes.sublist(at + 46, at + 46 + nameLength),
              allowMalformed: true)
          .replaceAll('\\', '/');
      if (path.startsWith('/') || path.split('/').contains('..')) {
        throw const FormatException('Unsafe CHARX path');
      }
      expandedSize += fileSize;
      if (fileSize > _maxBytes || expandedSize > _maxBytes) {
        throw const FormatException('CHARX archive expands beyond its limit');
      }
      at = next;
    }
    if (at != directoryAt + directorySize) {
      throw const FormatException('Invalid CHARX directory');
    }
  }

  static int _readLittle16(List<int> bytes, int at) =>
      bytes[at] | (bytes[at + 1] << 8);

  static int _readLittle32(List<int> bytes, int at) =>
      bytes[at] |
      (bytes[at + 1] << 8) |
      (bytes[at + 2] << 16) |
      (bytes[at + 3] << 24);

  static int _read32(List<int> b, int at) =>
      (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3];
  static String? _textKey(List<int> b, int at, int size) {
    final zero = b.indexOf(0, at);
    return zero < at || zero >= at + size
        ? null
        : ascii.decode(b.sublist(at, zero));
  }

  static bool _hasValidCrc(List<int> bytes, int offset, int size) {
    final expected = _read32(bytes, offset + 8 + size);
    var crc = 0xffffffff;
    for (var i = offset + 4; i < offset + 8 + size; i++) {
      crc ^= bytes[i];
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
      }
    }
    return (crc ^ 0xffffffff) == expected;
  }

  static List<int> _pngChunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    var crc = 0xffffffff;
    for (final byte in body) {
      crc ^= byte;
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
      }
    }
    crc ^= 0xffffffff;
    return [
      (data.length >> 24) & 255,
      (data.length >> 16) & 255,
      (data.length >> 8) & 255,
      data.length & 255,
      ...body,
      (crc >> 24) & 255,
      (crc >> 16) & 255,
      (crc >> 8) & 255,
      crc & 255
    ];
  }
}

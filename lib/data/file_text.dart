import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

// Text extraction for file attachments on their way into the model context.
// Kept out of the store so the sampling rules stay unit-testable without
// booting a Store.

/// Extensions that are binary by construction and never worth decoding. An
/// unknown extension is not on this list: it goes through the decode probe
/// instead, so a `.srt` or a vendor log format still reaches the model.
const binaryFileExts = {
  // archives & packages
  'zip', 'apk', 'aab', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'zst', 'jar',
  'war',
  // documents with non-plain encodings
  'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods', 'odp',
  'rtf', 'pages', 'numbers', 'key', 'epub', 'mobi', 'azw3', 'chm', 'ps',
  // design / fonts
  'psd', 'ai', 'eps', 'fig', 'sketch', 'xd', 'ttf', 'otf', 'woff', 'woff2',
  'eot',
  // compiled / executable
  'class', 'dex', 'so', 'dll', 'exe', 'msi', 'dmg', 'iso', 'bin', 'dat', 'db',
  'sqlite', 'sqlite3', 'realm', 'wallet',
  // media (routed to the photo/video pipeline instead of text injection)
  'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'heic', 'heif', 'avif', 'tiff',
  'tif', 'ico', 'raw', 'cr2', 'nef',
  'mp3', 'flac', 'wav', 'ogg', 'oga', 'm4a', 'aac', 'opus', 'wma', 'aiff',
  'mp4', 'mkv', 'webm', 'mov', 'avi', '3gp', '3g2', 'ts', 'm4v', 'wmv', 'mpg',
  'mpeg', 'flv', 'rmvb',
};

bool isBinaryExt(String path) =>
    binaryFileExts.contains(path.split('.').last.toLowerCase());

/// Hard ceiling on bytes even considered for sampling, so a 4 GB log dump is
/// rejected by the stat before a single byte is read.
const sampleMaxBytes = 2 * 1024 * 1024;

class FileSample {
  const FileSample(this.text, this.usedChars, this.omittedChars);
  final String text;

  /// Length of the rendered sample, including the omission marker.
  final int usedChars;

  /// characters of the file that did not make it into [text], zero on a full
  /// read; surfaced in the omission marker so the model knows it is seeing an
  /// excerpt
  final int omittedChars;
}

bool _looksBinary(Uint8List bytes) {
  if (bytes.isEmpty) return false;
  var control = 0;
  final probe = bytes.length > 8192 ? bytes.sublist(0, 8192) : bytes;
  for (final b in probe) {
    if (b < 0x09 || (b > 0x0D && b < 0x20)) control++;
  }
  // utf-8 multi-byte sequences never land in the control range, so a 2%
  // control share means a genuinely binary payload
  return control / probe.length > 0.02;
}

String _decode(Uint8List bytes) {
  try {
    return utf8.decode(bytes, allowMalformed: false);
  } catch (_) {
    // latin-1 maps every byte to a char so the excerpt stays decodable; the
    // printable-ratio probe already ran on the raw bytes
    return latin1.decode(bytes, allowInvalid: true);
  }
}

/// Reads up to [maxChars] of text from [path], or null when the file is
/// binary, unreadable, or empty. Over-budget files yield a head plus a tail
/// around an omission marker so both the opening and the most recent content
/// survive.
FileSample? sampleTextFile(String path, int maxChars, {String? name}) {
  final ext = (name ?? path).split('.').last.toLowerCase();
  if (const {'docx', 'xlsx', 'pptx', 'epub'}.contains(ext)) {
    final extracted = extractOfficeText(path, extension: ext);
    if (extracted == null) return null;
    if (extracted.length <= maxChars) {
      return FileSample(extracted, extracted.length, 0);
    }
    final head = (maxChars * .7).floor();
    final tail = maxChars - head;
    final omitted = extracted.length - maxChars;
    final text =
        '${extracted.substring(0, head)}\n[... $omitted characters omitted ...]\n${extracted.substring(extracted.length - tail)}';
    return FileSample(text, text.length, omitted);
  }
  if (isBinaryExt(path) || isBinaryExt(name ?? path)) return null;
  RandomAccessFile? raf;
  try {
    raf = File(path).openSync();
    final len = raf.lengthSync();
    if (len == 0 || len > sampleMaxBytes) return null;
    if (len <= maxChars) {
      final raw = raf.readSync(len);
      if (_looksBinary(raw)) return null;
      final text = _decode(raw);
      if (text.trim().isEmpty) return null;
      return FileSample(text, text.length, 0);
    }
    // 70% head, the rest tail; a mid-file cut can split a utf-8 sequence, so
    // each side decodes leniently on its own
    final headBytes = (maxChars * 0.7).floor();
    final tailBytes = maxChars - headBytes;
    final head = raf.readSync(headBytes);
    raf.setPositionSync(len - tailBytes);
    final tail = raf.readSync(tailBytes);
    final probe = Uint8List(headBytes + tailBytes)
      ..setRange(0, headBytes, head)
      ..setRange(headBytes, headBytes + tailBytes, tail);
    if (_looksBinary(probe)) return null;
    final headText = utf8.decode(head, allowMalformed: true);
    final tailText = utf8.decode(tail, allowMalformed: true);
    if (headText.trim().isEmpty && tailText.trim().isEmpty) return null;
    final body =
        '$headText\n[... ${len - maxChars} bytes omitted ...]\n$tailText';
    return FileSample(body, body.length, len - maxChars);
  } catch (_) {
    return null;
  } finally {
    try {
      raf?.closeSync();
    } catch (_) {}
  }
}

/// Only the XML needed for this format is inflated. The archive decoder
/// enforces each declared length during inflation and verifies the CRC.
String? extractOfficeText(String path, {String? extension}) {
  try {
    final file = File(path);
    if (file.lengthSync() > sampleMaxBytes) return null;
    final source = InputMemoryStream(file.readAsBytesSync());
    final entries = <String, ZipFileHeader>{};
    var expanded = 0;
    for (final header in ZipDirectory().headers(source, verify: true)) {
      expanded += header.uncompressedSize;
      if (entries.length >= 2000 ||
          entries.containsKey(header.filename) ||
          header.generalPurposeBitFlag.isOdd ||
          header.uncompressedSize > 8 * 1024 * 1024 ||
          expanded > 16 * 1024 * 1024) {
        return null;
      }
      entries[header.filename] = header;
    }
    if (entries.containsKey('META-INF/encryption.xml')) return null;
    final package = _Document(entries);
    final text = switch (extension ?? path.split('.').last.toLowerCase()) {
      'docx' => _paragraphs(package.xml('word/document.xml')),
      'xlsx' => package.workbook(),
      'pptx' => package
          .numbered('ppt/slides/slide')
          .map((key) => _paragraphs(package.xml(key)))
          .join('\n\n'),
      'epub' => package.book(),
      _ => '',
    };
    return text.trim().isEmpty ? null : text.trim();
  } catch (_) {
    return null;
  }
}

Iterable<XmlElement> _elements(XmlNode node, String localName) =>
    node.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local == localName);

String _paragraphs(XmlDocument document) {
  final paragraphs = _elements(document, 'p');
  String runs(XmlNode node) =>
      _elements(node, 't').map((e) => e.innerText).join();
  return paragraphs.isEmpty ? runs(document) : paragraphs.map(runs).join('\n');
}

class _Document {
  _Document(this.entries);
  final Map<String, ZipFileHeader> entries;

  XmlDocument xml(String name) {
    final header = entries[name]!;
    final file = header.file!
      ..verify = true
      ..throwOnError = true;
    final bytes = file.getStream().toUint8List();
    if (bytes.length != header.uncompressedSize ||
        getCrc32(bytes) != header.crc32) {
      throw const FormatException('Corrupt document');
    }
    final text = utf8.decode(bytes);
    if (text.contains('<!ENTITY')) {
      throw const FormatException('Custom entities');
    }
    return XmlDocument.parse(text);
  }

  Iterable<String> numbered(String prefix) {
    final parts = <int, String>{};
    for (final key in entries.keys) {
      if (!key.startsWith(prefix) || !key.endsWith('.xml')) continue;
      final number = int.tryParse(key.substring(prefix.length, key.length - 4));
      if (number != null) parts[number] = key;
    }
    return (parts.keys.toList()..sort()).map((i) => parts[i]!);
  }

  String workbook() {
    const table = 'xl/sharedStrings.xml';
    final strings = [
      if (entries.containsKey(table))
        for (final item in _elements(xml(table), 'si')) item.innerText
    ];
    final out = StringBuffer();
    for (final sheet in numbered('xl/worksheets/sheet')) {
      final start = out.length;
      for (final row in _elements(xml(sheet), 'row')) {
        var first = true;
        for (final cell
            in row.childElements.where((e) => e.name.local == 'c')) {
          final value = _elements(cell, 'v').firstOrNull?.innerText ?? '';
          final text = switch (cell.getAttribute('t')) {
            's' => strings[int.parse(value)],
            'inlineStr' => _elements(cell, 'is').firstOrNull?.innerText ?? '',
            _ => value,
          };
          if (text.isEmpty) continue;
          if (out.length == start) {
            out.writeln('[${p.posix.basenameWithoutExtension(sheet)}]');
          }
          if (!first) out.write(' | ');
          first = false;
          out.write(text);
          // A small shared string table can be referenced millions of times.
          if (out.length > 8 * 1024 * 1024) {
            throw const FormatException('Workbook too large');
          }
        }
        if (!first) out.writeln();
      }
    }
    return out.toString();
  }

  String book() {
    final container = xml('META-INF/container.xml');
    final path =
        _elements(container, 'rootfile').first.getAttribute('full-path')!;
    final package = xml(path);
    final manifest = {
      for (final item in _elements(package, 'item'))
        item.getAttribute('id')!: item.getAttribute('href')!
    };
    final chapters = <String>[];
    final seen = <String>{};
    for (final ref in _elements(package, 'itemref')) {
      final href = manifest[ref.getAttribute('idref')]!;
      final key = p.posix.normalize(p.posix.join(
          p.posix.dirname(path), Uri.decodeComponent(href.split('#').first)));
      if (!seen.add(key)) continue;
      final body = _elements(xml(key), 'body').first;
      for (final node in _elements(body, 'script')
          .followedBy(_elements(body, 'style'))
          .toList()) {
        node.remove();
      }
      chapters.add(body.descendants
          .whereType<XmlText>()
          .map((e) => e.value.trim())
          .where((s) => s.isNotEmpty)
          .join(' '));
    }
    return chapters.join('\n\n');
  }
}

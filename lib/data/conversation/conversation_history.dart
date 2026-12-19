import 'dart:async';
import 'dart:isolate';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/perf.dart';
import '../ai/wire.dart' show ChatTurn, attachmentBudget;
import '../ai/compaction.dart';
import '../ai/content.dart';
import '../ai/media_probe.dart';
import '../ai/schema.dart' show ModelCaps;
import '../file_text.dart';
import '../image_attachment.dart';
import '../models.dart';
import '../workspace/app_dirs.dart';

// Sample each file independently so later attachments cannot rewrite history.
const _inlineFileMaxChars = 40000;

/// One media file, encoded and ready for a request: the base64 payload with no
/// `data:` wrapper, because every adapter writes the mime beside it anyway.
final class _Encoded {
  const _Encoded(
      {required this.payload, required this.mime, this.width, this.height});
  final String payload;
  final String mime;

  /// Resolution, read from the encoded header. Only the context estimate reads
  /// it: the wire payload is the base64 either way.
  final int? width;
  final int? height;
}

/// Encoded attachments, kept so a picture is read and base64 encoded once per
/// file instead of once per reply.
///
/// Budgeted by what the value costs the heap rather than by the file on disk:
/// base64 is four thirds of the file and a Dart string is two bytes a
/// character, so one 5 MB photo sits here as about 13 MB. The budget is set to
/// hold a default window of ordinary phone photos, and overrunning it costs
/// nothing but a re-encode, so a stingier number would only be a different
/// guess at the same thing.
final ByteLruCache<String, _Encoded> _mediaCache =
    ByteLruCache<String, _Encoded>(
  maxBytes: 32 * 1024 * 1024,
  sizeOf: (_, v) => v.payload.length * 2,
);

const _maxPdfBytes = 5 * 1024 * 1024;
const _unavailable =
    'The contents are unavailable to you. Do not guess. Tell the user honestly that you cannot read this attachment directly.';

// A single item can be measured, summarized and sent several times. Keep only
// its rendered sample and invalidate on file replacement.
final _samples = ByteLruCache<String, ({String? text})>(
  maxBytes: 4 * 1024 * 1024,
  sizeOf: (key, value) => 2 * (key.length + (value.text?.length ?? 0)) + 64,
);

// Compaction and rendering share a request-local snapshot, including misses.
final _sampleScope = Object();
typedef _FileKey = (String, String?);

Future<T> withFileSamples<T>(Iterable<Msg> messages, Future<T> Function() build) async {
  if (Zone.current[_sampleScope] != null) return build();
  final files = <_FileKey>{
    for (final m in messages)
      if (m.kind == MsgKind.file && !m.isVoice && m.data['path'] is String)
        (m.data['path'] as String, m.data['name'] as String?),
  };
  final prepared = <_FileKey, String?>{};
  for (final file in files) {
    prepared[file] = await _readSample(file);
  }
  return runZoned(build, zoneValues: {_sampleScope: prepared});
}

Future<String?> _readSample(_FileKey file) async {
  final (path, name) = file;
  try {
    final stat = await File(path).stat();
    if (stat.type != FileSystemEntityType.file || stat.size > sampleMaxBytes) return null;
    final key = [path, name, stat.size, stat.modified.microsecondsSinceEpoch].join('|');
    final hit = _samples.get(key);
    if (hit != null) return hit.text;
    final text = await Isolate.run(() => sampleTextFile(path, _inlineFileMaxChars, name: name)?.text);
    _samples.put(key, (text: text));
    return text;
  } catch (_) {
    return null;
  }
}

String? _sample(Msg message) {
  final path = message.data['path'] as String?;
  if (path == null || path.isEmpty) return null;
  try {
    final name = message.data['name'] as String?;
    final prepared = Zone.current[_sampleScope] as Map<_FileKey, String?>?;
    if (prepared != null) return prepared[(path, name)];
    final stat = File(path).statSync();
    if (stat.type != FileSystemEntityType.file || stat.size > sampleMaxBytes) {
      return null;
    }
    final key =
        [path, name, stat.size, stat.modified.microsecondsSinceEpoch].join('|');
    final hit = _samples.get(key);
    if (hit != null) return hit.text;
    final text = sampleTextFile(path, _inlineFileMaxChars, name: name)?.text;
    _samples.put(key, (text: text));
    return text;
  } catch (_) {
    return null;
  }
}

String describeConversationMessage(Msg m,
    {required String Function(String) stickerMeaning,
    bool deferAttachments = false}) {
  final cap = m.text.isEmpty ? '' : '\n${m.text}';
  switch (m.kind) {
    case MsgKind.text:
      return m.text;
    case MsgKind.photo:
      return '[Photo attached]$cap';
    case MsgKind.video:
    case MsgKind.music:
    case MsgKind.file:
      if (m.isVoice) return '[Voice: ${m.voiceText}]';
      final kind = switch (m.kind) {
        MsgKind.music => 'Audio file',
        MsgKind.video => 'Video',
        _ => 'File',
      };
      final name = m.data['name'] ?? kind;
      final size = fileSize((m.data['size'] as num?) ?? 0);
      final label = '[$kind: $name ($size)]';
      final text = m.kind == MsgKind.file ? _sample(m) : null;
      if (text != null) return '$label\n```\n$text\n```$cap';
      return deferAttachments ? '$label$cap' : '$label $_unavailable$cap';
    case MsgKind.location:
      return '[Location: ${m.data['lat']}, ${m.data['lng']}]$cap';
    case MsgKind.contact:
      return '[Contact: ${m.data['name']}, ${m.data['phone']}]$cap';
    case MsgKind.poll:
      final opts = ((m.data['opts'] as List?) ?? const []).join(' / ');
      final mine = List<int>.from((m.data['mine'] as List?) ?? const []);
      final all = List<String>.from((m.data['opts'] as List?) ?? const []);
      final picked = [
        for (final i in mine)
          if (i >= 0 && i < all.length) all[i]
      ].join(', ');
      final custom = '${m.data['custom'] ?? ''}'.trim();
      final skipped =
          m.data['skipped'] == true || '${m.data['skipped'] ?? ''}' == 'true';
      final extra = skipped
          ? ' (skipped by the user)'
          : (picked.isEmpty && custom.isEmpty
              ? ''
              : ' (answered: ${[
                  if (picked.isNotEmpty) picked,
                  if (custom.isNotEmpty) 'custom: $custom'
                ].join('; ')})');
      return '[Poll: ${m.data['q']} options: $opts]$extra';
    case MsgKind.sticker:
      final emoji = '${m.data['emoji'] ?? ''}';
      final sid = m.data['sid'] == null ? '' : ' ${m.data['sid']}';
      // an image or gif sticker carries no glyph, so without its library
      // metadata the model only sees an opaque id and cannot learn what it
      // means or pick a fitting one later; the emotion word and tags are
      // the meaning it was saved under
      final meaning = stickerMeaning('${m.data['sid'] ?? ''}');
      return '[Sticker$sid: ${emoji.isEmpty ? 'image sticker' : emoji}$meaning]';
    case MsgKind.transfer:
      final label = m.data['kind'] == 'redpacket' ? 'Red packet' : 'Transfer';
      final note = '${m.data['note'] ?? ''}'.trim();
      return '[$label card: ${m.data['amount']}${note.isEmpty ? '' : ', note "$note"'} — ${m.data['status'] ?? 'pending'}]';
    case MsgKind.gift:
      return "[Gift card: ${m.data['title'] ?? 'a gift'}. The user sent this to you. Respond in character.]";
    case MsgKind.trace:
      // a trace row is a service message and never reaches this, the case
      // exists so the switch stays total
      return '';
    case MsgKind.html:
    case MsgKind.latex:
      // the source already sits in the tool call that sent it, repeating it
      // here would only burn context. A card the engine refused is marked on
      // the message, so the model learns the syntax was wrong and can send a
      // fixed one; the user only sees the small notice.
      final what = m.kind == MsgKind.html ? 'HTML' : 'LaTeX';
      final err = '${m.data['renderError'] ?? ''}';
      if (err.isNotEmpty) {
        return '[$what card render FAILED: $err. The user sees a small notice, not the source. Send a corrected version or move on.]$cap';
      }
      return '[$what card rendered]$cap';
  }
}

/// Reads a media file, encodes it once, and hands back everything the request
/// needs from it.
///
/// Chat Completions is stateless, so the same picture used to be read off the
/// disk and base64 encoded again for every single reply: once per turn the
/// user typed anything at all. [_mediaCache] keeps the encoding, so the second
/// and later replies over a picture cost nothing but the bytes on the wire.
Future<_Encoded?> _encoded(String? path, {required bool pdf}) async {
  if (path == null) return null;
  try {
    final f = File(path);
    final length = await f.length();
    if (length == 0 ||
        length > (pdf ? _maxPdfBytes : imageAttachmentMaxSourceBytes)) {
      return null;
    }
    // the key carries size and mtime, so a path the system later hands out
    // for a different file cannot serve the previous file's bytes
    final key =
        '$pdf|$path|$length|${(await f.lastModified()).microsecondsSinceEpoch}';
    final cached = _mediaCache.get(key);
    if (cached != null) return cached;
    if (pdf) {
      final bytes = await f.readAsBytes();
      if (bytes.length != length) return null;
      final raw = latin1.decode(bytes);
      if (!raw.startsWith('%PDF-') ||
          !raw.contains('%%EOF') ||
          raw.contains('/Encrypt')) {
        return null;
      }
      final hit =
          _Encoded(payload: base64Encode(bytes), mime: 'application/pdf');
      _mediaCache.put(key, hit);
      return hit;
    }
    final safe = await normalizeImageAttachment(path);
    if (safe == null) return null;
    final size = imagePixelSize(safe.bytes);
    final hit = _Encoded(
      payload: base64Encode(safe.bytes),
      mime: safe.mime,
      width: size?.width,
      height: size?.height,
    );
    _mediaCache.put(key, hit);
    return hit;
  } catch (_) {
    return null;
  }
}

/// Use the same visible rows and checkpoint for labels and inline quotes.
({List<Msg> rows, int start}) _historyRows(
    Iterable<Msg> messages, Compaction? checkpoint) {
  final rows = [
    for (final m in messages)
      if (!m.service &&
          (m.text.isNotEmpty || m.kind != MsgKind.text || m.recalled))
        m,
  ];
  final cut = compactionCutIndex(rows, checkpoint);
  return (rows: rows, start: cut < 0 ? 0 : cut);
}

Msg? numberedUserMessage(
    Iterable<Msg> messages, Compaction? checkpoint, int number) {
  final (:rows, :start) = _historyRows(messages, checkpoint);
  final users = rows.skip(start).where((m) => m.out);
  return users.skip(number - 1).firstOrNull;
}

bool _plainBubble(Msg m) =>
    !m.out &&
    m.kind == MsgKind.text &&
    !m.edited &&
    !m.pinned &&
    !m.recalled &&
    m.reply == null;

bool _joinsBubble(Msg first, Msg next) {
  if (!_plainBubble(next) || first.proactive != next.proactive) return false;
  final group = first.data['bubbleGroup'];
  if (group != next.data['bubbleGroup']) return false;
  // Legacy messages predate reply groups. Avoid joining separate check-ins.
  return group != null ||
      (!first.proactive &&
          next.time - first.time < const Duration(minutes: 15).inMilliseconds);
}

String _companionBody(Msg m, String body, Map<String, int> numbers) {
  if (m.recalled) {
    body =
        '(you recalled this message${m.recalledText.isEmpty ? '' : ': ${m.recalledText}'})';
  }
  if (m.edited) body += ' (edited)';
  if (m.pinned) body += ' (pinned)';
  final reply = m.reply;
  if (reply != null) {
    final legacy =
        reply.length <= 6 ? reply : reply.substring(reply.length - 6);
    body = '(replying to #${numbers[reply] ?? legacy}) $body';
  }
  return body;
}

/// Keep checkpoint anchors intact. A combined turn ends at its last bubble,
/// so advancing a checkpoint never replays part of the summarized reply.
List<HistoryItem> conversationHistoryItems(
  Iterable<Msg> messages, {
  required String Function(String) stickerMeaning,
  bool companion = false,
  Compaction? checkpoint,
}) {
  final (:rows, :start) = _historyRows(messages, checkpoint);
  final items = <HistoryItem>[];
  final numbers = <String, int>{};
  for (var i = 0; i < rows.length; i++) {
    final m = rows[i];
    var body = '';
    if (i >= start && !(companion && m.recalled)) {
      body = describeConversationMessage(m,
          stickerMeaning: stickerMeaning, deferAttachments: m.out);
    }
    if (companion && i >= start) {
      body = _companionBody(m, body, numbers);
      if (m.out) {
        final number = numbers.length + 1;
        numbers[m.id] = number;
        final showTime = number == 1 ||
            m.time - rows[i - 1].time >=
                const Duration(minutes: 15).inMilliseconds ||
            !sameDay(m.time, rows[i - 1].time);
        final clock = showTime ? ' ${hm(m.time)}' : '';
        body = '[$number$clock] $body';
      } else if (_plainBubble(m)) {
        final lines = [body];
        while (i + 1 < rows.length && _joinsBubble(m, rows[i + 1])) {
          lines.add(rows[++i].text);
        }
        body = lines.join('\n');
      }
    }
    items.add(HistoryItem(
      id: rows[i].id,
      role: m.out ? 'user' : 'assistant',
      time: rows[i].time,
      content: body,
      fingerprint: jsonEncode(m.data),
    ));
  }
  return items;
}

/// Assemble the complete checkpoint tail before measuring the model window.
Future<List<ChatTurn>> buildConversationTurns({
  required List<HistoryItem> items,
  required Iterable<Msg> messages,
  required Compaction? checkpoint,
  required ModelCaps capabilities,
  String? workspaceChatId,
  required void Function(List<ChatTurn>) injectDepth,
}) async {
  final turns = assembleTurns(items, checkpoint);
  var remaining = attachmentBudget;
  final byId = {
    for (final m in messages)
      if (m.out && !m.recalled) m.id: m
  };
  for (var i = 0; i < turns.length; i++) {
    final turn = turns[i];
    final m = byId[turn.sourceId];
    if (m == null || m.isVoice) continue;
    final picture = m.kind == MsgKind.photo ||
        (m.kind == MsgKind.sticker && (m.data['emoji'] ?? '') == '');
    if (!picture &&
        m.kind != MsgKind.video &&
        m.kind != MsgKind.music &&
        m.kind != MsgKind.file) {
      continue;
    }
    if (m.kind == MsgKind.file && _sample(m) != null) continue;
    final path = m.data['path'] as String?;
    final name =
        safeFileName(m.data['name'] as String? ?? p.basename(path ?? 'file'));
    final pdf = m.kind == MsgKind.file && name.toLowerCase().endsWith('.pdf');
    final encoded = remaining > 0 &&
            ((picture && capabilities.vision) || (pdf && capabilities.pdf))
        ? await _encoded(path, pdf: pdf)
        : null;
    final inline =
        encoded != null && encoded.payload.length <= remaining ? encoded : null;
    remaining -= inline?.payload.length ?? 0;
    final guest = workspaceChatId == null || path == null
        ? null
        : await chatAttachmentPath(workspaceChatId, m.id, path, name);
    final access = guest == null
        ? _unavailable
        : 'Saved at $guest. Not inline-readable. Use workspace tools to inspect it if needed.';
    final hint = picture ? '${ImagePart.invisibleImage} $access' : access;
    final ContentPart part;
    if (inline == null) {
      final reason =
          picture && capabilities.vision && encoded == null && remaining > 0
              ? 'The image could not be safely decoded. '
              : '';
      part = TextPart('[$reason$hint]');
    } else if (pdf) {
      part = PdfPart(inline.payload, name, hint);
    } else {
      part = ImagePart(inline.payload, inline.mime,
          pixelWidth: inline.width, pixelHeight: inline.height, fallback: hint);
    }
    turns[i] = ChatTurn(turn.role, [...turn.content, part], sourceId: m.id);
  }
  injectDepth(turns);
  return turns;
}

import 'dart:convert';
import 'dart:io';

import '../../core/perf.dart';
import '../ai/wire.dart' show ChatTurn;
import '../ai/compaction.dart';
import '../ai/content.dart';
import '../ai/media_probe.dart';
import '../ai/schema.dart' show ModelCaps;
import '../file_text.dart';
import '../models.dart';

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

/// Ceiling on one picture, above which the bytes are dropped rather than
/// shrunk: a request the provider rejects costs the whole reply.
const _maxImageBytes = 5 * 1024 * 1024;

String describeConversationMessage(Msg m,
    {required String Function(String) stickerMeaning}) {
  final cap = m.text.isEmpty ? '' : '\n${m.text}';
  switch (m.kind) {
    case MsgKind.text:
      return m.text;
    case MsgKind.photo:
      return '[Photo attached]$cap';
    case MsgKind.video:
      return '[Video: ${m.data['name'] ?? 'video'} (${fileSize((m.data['size'] as num?) ?? 0)})]$cap';
    case MsgKind.file:
      final name = '${m.data['name'] ?? 'file'}';
      final size = (m.data['size'] as num?) ?? 0;
      var body = '';
      final path = m.data['path'] as String?;
      // anything that decodes as mostly-printable text goes in, not just a
      // fixed extension whitelist: unknown log formats and subtitles reach
      // the model, while archives and documents are skipped by the sampler
      if (path != null && size <= sampleMaxBytes) {
        final s = sampleTextFile(path, _inlineFileMaxChars);
        if (s != null) {
          body = '\n```\n${s.text}\n```';
        }
      }
      return '[File: $name (${fileSize(size)})]$body$cap';
    case MsgKind.music:
      return '[Audio file: ${m.data['name'] ?? 'audio'} (${fileSize((m.data['size'] as num?) ?? 0)})]$cap';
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
      final label =
          m.data['kind'] == 'redpacket' ? 'Red packet' : 'Transfer';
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
      if (err.isNotEmpty)
        return '[$what card render FAILED: $err. The user sees a small notice, not the source. Send a corrected version or move on.]$cap';
      return '[$what card rendered]$cap';
  }
}

const _imageMimes = {
  'png': 'image/png',
  'webp': 'image/webp',
  'gif': 'image/gif'
};
/// Reads a media file, encodes it once, and hands back everything the request
/// needs from it.
///
/// Chat Completions is stateless, so the same picture used to be read off the
/// disk and base64 encoded again for every single reply: once per turn the
/// user typed anything at all. [_mediaCache] keeps the encoding, so the second
/// and later replies over a picture cost nothing but the bytes on the wire.
Future<_Encoded?> _encoded(String? path) async {
  if (path == null) return null;
  try {
    final f = File(path);
    final length = await f.length();
    if (length > _maxImageBytes) return null;
    final ext = path.split('.').last.toLowerCase();
    final mime = (_imageMimes[ext] ?? 'image/jpeg');
    // the key carries size and mtime, so a path the system later hands out
    // for a different file cannot serve the previous file's bytes
    final key =
        '$path|$length|${(await f.lastModified()).millisecondsSinceEpoch}';
    final cached = _mediaCache.get(key);
    if (cached != null) return cached;
    final bytes = await f.readAsBytes();
    final size = imagePixelSize(bytes);
    final hit = _Encoded(
      payload: base64Encode(bytes),
      mime: mime,
      width: size?.width,
      height: size?.height,
    );
    _mediaCache.put(key, hit);
    return hit;
  } catch (_) {
    return null;
  }
}

/// Flat transcript used for token estimation and compaction.
List<HistoryItem> conversationHistoryItems(
  Iterable<Msg> messages, {
  required String Function(String) stickerMeaning,
  String Function(Msg message, String body)? describeCompanion,
}) {
  final items = <HistoryItem>[];
  for (final m in messages) {
    if (m.service || (m.kind == MsgKind.text && m.text.isEmpty && !m.recalled)) {
      continue;
    }
    final body = m.recalled && describeCompanion != null
        ? ''
        : describeConversationMessage(m, stickerMeaning: stickerMeaning);
    items.add(HistoryItem(
      id: m.id,
      role: m.out ? 'user' : 'assistant',
      time: m.time,
      content: describeCompanion?.call(m, body) ?? body,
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
  required void Function(List<ChatTurn>) injectDepth,
}) async {
  final turns = assembleTurns(items, checkpoint);
  if (capabilities.vision) {
    final pictures = {
      for (final m in messages)
        if (m.out && !m.recalled && (m.kind == MsgKind.photo ||
            (m.kind == MsgKind.sticker && (m.data['emoji'] ?? '') == '')))
          m.id: m.data['path'] as String?,
    };
    for (var i = 0; i < turns.length; i++) {
      final turn = turns[i];
      final path = pictures[turn.sourceId];
      if (path == null) continue;
      final image = await _encoded(path);
      if (image == null) continue;
      turns[i] = ChatTurn(turn.role, [
        ...turn.content,
        ImagePart(image.payload, image.mime,
            pixelWidth: image.width, pixelHeight: image.height),
      ], sourceId: turn.sourceId);
    }
  }
  injectDepth(turns);
  return turns;
}

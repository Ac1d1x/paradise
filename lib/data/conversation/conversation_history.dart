import 'dart:convert';
import 'dart:io';

import '../../core/perf.dart';
import '../ai/wire.dart' show ChatTurn;
import '../ai/compaction.dart';
import '../ai/content.dart';
import '../ai/media_probe.dart';
import '../ai/schema.dart' show ModelCaps;
import '../ai/tokenizer.dart' show truncateHistory;
import '../file_text.dart';
import '../models.dart';

// Inline file injection ceilings, in characters. A single file never exceeds
// _inlineFileMaxChars (over-budget files still go in as a head+tail excerpt,
// see sampleTextFile), and the whole request never carries more than
// _inlineFilesTotalChars of file content on top of the transcript. The request
// builder also truncates against the context window afterwards, so even a
// worst-case CJK file lands in a window that was sized for it.
const _inlineFileMaxChars = 40000;
const _inlineFilesTotalChars = 120000;

// Mutable allowance handed across the per-message describe calls inside one
// history build, so the newest files win when everything does not fit.
class _InlineBudget {
  _InlineBudget(this.left);
  int left;
}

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

/// Same ceiling for a clip, which Gemini caps far higher than a picture but
/// not without limit.
const _maxVideoBytes = 15 * 1024 * 1024;

String describeConversationMessage(Msg message,
        {required String Function(String) stickerMeaning}) =>
    _describe(message, stickerMeaning);

String _describe(Msg m, String Function(String) stickerMeaning,
    [_InlineBudget? budget]) {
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
      if (path != null &&
          size <= sampleMaxBytes &&
          (budget == null || budget.left > 0)) {
        final room = budget == null
            ? _inlineFileMaxChars
            : (budget.left < _inlineFileMaxChars
                ? budget.left
                : _inlineFileMaxChars);
        final s = sampleTextFile(path, room);
        if (s != null) {
          budget?.left -= s.usedChars;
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

/// The mime types named by extension. A picture that is not one of the three
/// still rides as a jpeg, which is what a phone camera and every gallery
/// picker hand over; a video has no such fallback, so an unknown container is
/// dropped rather than announced as something the provider cannot read.
///
/// Gemini takes inline video but caps the whole request near 20 MB, and
/// base64 inflates by 4/3, so phone clips above 15 MB stay text-only rather
/// than failing the request.
const _imageMimes = {
  'png': 'image/png',
  'webp': 'image/webp',
  'gif': 'image/gif'
};
const _videoMimes = {
  'mp4': 'video/mp4',
  'webm': 'video/webm',
  'mov': 'video/quicktime',
  'mkv': 'video/x-matroska',
  'avi': 'video/x-msvideo',
  '3gp': 'video/3gpp',
  'm4v': 'video/mp4',
  'mpeg': 'video/mpeg',
  'mpg': 'video/mpeg',
};

/// Reads a media file, encodes it once, and hands back everything the request
/// needs from it.
///
/// Chat Completions is stateless, so the same picture used to be read off the
/// disk and base64 encoded again for every single reply: once per turn the
/// user typed anything at all. [_mediaCache] keeps the encoding, so the second
/// and later replies over a picture cost nothing but the bytes on the wire.
Future<_Encoded?> _encoded(String? path, {required bool video}) async {
  if (path == null) return null;
  try {
    final f = File(path);
    final length = await f.length();
    if (length > (video ? _maxVideoBytes : _maxImageBytes)) return null;
    final ext = path.split('.').last.toLowerCase();
    final mime = video ? _videoMimes[ext] : (_imageMimes[ext] ?? 'image/jpeg');
    if (mime == null) return null;
    // the key carries size and mtime, so a path the system later hands out
    // for a different file cannot serve the previous file's bytes
    final key =
        '$path|$length|${(await f.lastModified()).millisecondsSinceEpoch}';
    final cached = _mediaCache.get(key);
    if (cached != null) return cached;
    final bytes = await f.readAsBytes();
    final size = video ? null : imagePixelSize(bytes);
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
  final real = messages
      .where((m) =>
          !m.service &&
          (m.text.isNotEmpty || m.kind != MsgKind.text || m.recalled))
      .toList();
  final budget = _InlineBudget(_inlineFilesTotalChars);
  // spend the allowance newest first: a file in the current turn matters
  // more than one fifty messages back, and the oldest ones drop to their
  // placeholder line without it. Both plain and companion modes share this
  // budget so inline files cannot bypass the cap when human mode is active.
  final items = <HistoryItem>[
    for (final m in real.reversed)
      () {
        final body = (m.recalled && describeCompanion != null)
            ? ''
            : _describe(m, stickerMeaning, budget);
        return HistoryItem(
          id: m.id,
          role: m.out ? 'user' : 'assistant',
          time: m.time,
          content: describeCompanion != null ? describeCompanion(m, body) : body,
        );
      }(),
  ];
  return items.reversed.toList();
}

/// Rebuilds the request turns, carrying real attachments for the pictures
/// that are worth their bytes.
///
/// The protocol is stateless, so the window goes up whole every turn; what
/// the client decides is how much of it is media. Every picture the user ever
/// sent used to be re-encoded into each request, which made one message cost
/// 1.33x every byte the chat had ever been shown and the bill grow with the
/// square of the photo count. Now only the newest few ride along and the rest
/// keep their `[Photo attached]` line.
Future<List<ChatTurn>> buildConversationTurns({
  required List<HistoryItem> items,
  required Iterable<Msg> messages,
  required Compaction? checkpoint,
  required ModelCaps capabilities,
  required int historyImages,
  required void Function(List<ChatTurn>) injectDepth,
  required int? Function() contextWindow,
}) async {
  final byItem = {for (final h in items) h.id: h};
  final byMsg = {for (final m in messages) m.id: m};
  var turns = assembleTurns(items, checkpoint);

  // sticker images ride the same path as photos but only into a chain that
  // can see: handing an image part to a text model fails the whole request,
  // and the same gate covers photos and videos or a fallback that answers
  // blind brings the whole run down with a 400
  final media = await _loadMedia(turns, byMsg,
      vision: capabilities.vision,
      video: capabilities.video,
      limit: historyImages);

  // rebuild the tail with the media that made the cut, the summary head stays
  // text only and a picture that did not simply keeps its placeholder
  final rebuilt = <ChatTurn>[];
  for (final turn in turns) {
    final source = turn.sourceId == null ? null : byItem[turn.sourceId];
    final msg = turn.sourceId == null ? null : byMsg[turn.sourceId];
    final encoded = msg == null ? null : media[msg.id];
    // the assistant's own media never goes up: the provider already has it,
    // and the describe line is what tells the model it is there
    if (source == null || msg == null || !msg.out || encoded == null) {
      rebuilt.add(turn);
      continue;
    }
    final part = msg.kind == MsgKind.video
        ? VideoPart(encoded.payload, encoded.mime,
            seconds: (msg.data['duration'] as num?)?.toInt())
        : ImagePart(encoded.payload, encoded.mime,
            pixelWidth: encoded.width, pixelHeight: encoded.height);
    rebuilt.add(ChatTurn(turn.role, [TextPart(source.content), part],
        sourceId: turn.sourceId));
  }
  turns = rebuilt;

  // the card goes in after the rebuild so an attachment never eats the slot
  injectDepth(turns);

  // a last resort when compaction is off or has not run yet
  final window = contextWindow();
  return window == null ? turns : truncateHistory(turns, window);
}

/// The attachments one request carries, keyed by the message they came from.
///
/// Newest first, and only [limit] of the answered ones: a picture the user is
/// replying to is the question rather than history, so a batch of ten photos
/// still all go up, but the tenth photo from last week does not. A file that
/// cannot be encoded hands its slot down to the next picture back instead of
/// wasting it, so one oversized original cannot starve the ones behind it.
Future<Map<String, _Encoded>> _loadMedia(
  List<ChatTurn> turns,
  Map<String, Msg> byMsg, {
  required bool vision,
  required bool video,
  required int limit,
}) async {
  final out = <String, _Encoded>{};
  if (limit <= 0 || (!vision && !video)) return out;
  // everything after the last thing the assistant said is still the pending
  // turn, whatever the ceiling says
  var lastAnswer = -1;
  for (var i = 0; i < turns.length; i++) {
    if (turns[i].role != 'user') lastAnswer = i;
  }
  var carried = 0;
  for (var i = turns.length - 1; i >= 0; i--) {
    final pending = i > lastAnswer;
    if (!pending && carried >= limit) break;
    final msg = turns[i].sourceId == null ? null : byMsg[turns[i].sourceId];
    if (msg == null || !msg.out) continue;
    final isVideo = msg.kind == MsgKind.video;
    if (msg.kind != MsgKind.photo && !isVideo && msg.kind != MsgKind.sticker)
      continue;
    // emoji stickers are already glyphs in the text, and nothing rides a
    // chain that cannot see it
    if (!isVideo && !vision) continue;
    if (isVideo && !video) continue;
    if (msg.kind == MsgKind.sticker && '${msg.data['emoji'] ?? ''}'.isNotEmpty)
      continue;
    final hit = await _encoded(msg.data['path'] as String?, video: isVideo);
    if (hit == null) continue;
    if (!pending) carried++;
    out[msg.id] = hit;
  }
  return out;
}

import '../../l10n/x.dart';
import 'wire.dart';
import 'content.dart';

// rough token estimate for mixed cjk and latin
// cjk glyphs are close to one token each, latin runs about four chars per token
bool _isCjk(int rune) =>
    (rune >= 0x3000 && rune <= 0x303f) ||
    (rune >= 0x3400 && rune <= 0x4dbf) ||
    (rune >= 0x4e00 && rune <= 0x9fff) ||
    (rune >= 0xf900 && rune <= 0xfaff) ||
    (rune >= 0xff00 && rune <= 0xffef);

int estimateTokens(String text) {
  if (text.isEmpty) return 0;
  var cjk = 0;
  var other = 0;
  for (final rune in text.runes) {
    if (_isCjk(rune)) {
      cjk++;
    } else {
      other++;
    }
  }
  return (cjk + other / 3.6).ceil();
}

// ── what a picture costs the window ─────────────────────────────────────
// Vision models bill by pixels, not by characters: a picture is cut into
// tiles of about 512 px and every tile turns into a fixed handful of tokens.
// The transcript only ever described a photo in five words, so the app priced
// a window full of them at almost nothing and neither compaction nor
// truncation ever fired on a chat whose context was really full. The numbers
// below sit slightly high on purpose: compacting a turn before the provider
// asks is cheap, being refused mid sentence is not.

const _tileEdge = 512;
const _tokensPerTile = 85;
const _mediaBaseTokens = 85;

/// An unreadable size is not a free picture. Compressed bytes say nothing
/// about pixels (a twelve megapixel shot and a sticker can share a file size),
/// so an unknown resolution is billed as a mid sized one.
const _unknownEdge = 1024;

int imageTokens({int? width, int? height}) {
  final w = (width == null || width <= 0) ? _unknownEdge : width;
  final h = (height == null || height <= 0) ? _unknownEdge : height;
  final tiles = ((w + _tileEdge - 1) ~/ _tileEdge) * ((h + _tileEdge - 1) ~/ _tileEdge);
  return _mediaBaseTokens + tiles * _tokensPerTile;
}

/// What one content part adds to the window. A tool call and its result are
/// replayed with the next request, so they belong here too even though the
/// user never sees them.
// TextPart is immutable. Estimates live only as long as their source part.
final _textCosts = Expando<int>();
int estimatePartTokens(ContentPart part) => switch (part) {
      PdfPart(:final data) => (data.length * 0.75 / 4).ceil(),
      TextPart(:final text) => _textCosts[part] ??= estimateTokens(text),
      ImagePart(:final pixelWidth, :final pixelHeight) => imageTokens(width: pixelWidth, height: pixelHeight),
      ReasoningPart(:final text, :final signature, :final encrypted, :final redacted) =>
        16 + estimateTokens(text) + estimateTokens(signature ?? '') + estimateTokens(encrypted ?? '') + estimateTokens(redacted ?? ''),
      ToolCallPart(:final name, :final args) => 48 + estimateTokens(name) + estimateTokens(args.toString()),
      ToolResultPart(:final name, :final result, :final images) => 24 + estimateTokens(name) + estimateTokens(result) + images.fold<int>(0, (sum, image) => sum + imageTokens(width: image.pixelWidth, height: image.pixelHeight)),
    };

// the K and M suffixes read the same in every language we ship, only the
// grouping of the digits moves
String formatTokens(num value) {
  if (value <= 0) return L10n.current.aiTokensUnknown;
  if (value >= 1000000) return '${_trim(value / 1000000)}M';
  if (value >= 1000) return '${(value / 1000).round()}K';
  return value.toStringAsFixed(0);
}

String _trim(double v) => v >= 10 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

String formatDuration(int ms) => ms < 1000 ? '${ms.round()}ms' : '${(ms / 1000).toStringAsFixed(1)}s';

int _turnTokens(ChatTurn turn, int overhead) => turn.content.fold<int>(
    overhead, (total, part) => total + estimatePartTokens(part));

/// What one request costs the window, pictures included.
///
/// This walks the assembled turns rather than the text transcript on purpose.
/// The transcript describes a photo as five words, so counting it there prices
/// a window full of pictures at nothing; the turns are what actually goes over
/// the wire, and each [ImagePart] carries the resolution its own cost is
/// derived from. [system] is counted too, because a persona, a world book and
/// a skill listing are the part of the request the transcript never sees.
int estimateRequestTokens(List<ChatTurn> turns, {String system = '', int overheadPerTurn = 4}) {
  var total = system.isEmpty ? 0 : overheadPerTurn + estimateTokens(system);
  for (final turn in turns) {
    total += _turnTokens(turn, overheadPerTurn);
  }
  return total;
}

bool needsCompaction(List<ChatTurn> turns, int contextWindow, double triggerRatio, {String system = ''}) {
  if (contextWindow <= 0) return false;
  return estimateRequestTokens(turns, system: system) > contextWindow * triggerRatio;
}

/// Last resort after compaction. Keep a contiguous suffix starting at a
/// question, with headroom for the next reply. Never drop the last question.
List<ChatTurn> truncateHistory(List<ChatTurn> turns, int contextWindow,
    {String system = '', double keepRatio = 0.5}) {
  if (contextWindow <= 0 || turns.isEmpty) return turns;
  var tokens = system.isEmpty ? 0 : 4 + estimateTokens(system);
  var cut = -1;
  for (var i = turns.length - 1; i >= 0; i--) {
    final turn = turns[i];
    tokens += _turnTokens(turn, 4);
    if (turn.role == 'user' && (cut < 0 || tokens <= contextWindow * keepRatio)) {
      cut = i;
    }
    if (tokens > contextWindow * 0.9 && cut >= 0) return turns.sublist(cut);
  }
  return turns;
}

/// Streaming bubble splitter that separates conversational prose on newlines
/// while protecting structured Markdown blocks (code fences, tables, lists,
/// blockquotes, headings) and splitting inline `[sticker: ...]` directives into
/// standalone segments.
class BubbleSplitter {
  BubbleSplitter({this.enabled = true, this.autoSplitChars = 140});

  /// When false, prose stays in a single bubble (inline `[sticker:...]` still
  /// extracts cleanly).
  final bool enabled;

  /// Soft fallback split threshold for very long single-line prose with no
  /// newline at all. Zero disables the fallback.
  final int autoSplitChars;

  static final voiceLine =
      RegExp(r'^\[voice:([^\n\]]*)\]$', caseSensitive: false);
  static final RegExp stickerTokenRe = RegExp(
    r'\[sticker:\s*([^\]]+?)\s*\]',
    caseSensitive: false,
  );
  static final _listRe = RegExp(r'^\s*(?:[-*+]\s+|\d+[.)]\s+)');
  static final _quoteRe = RegExp(r'^\s*>\s?');
  static final _headingRe = RegExp(r'^\s*#{1,6}\s+');
  static final _stopSentence = RegExp(r'[。！？!?…]+|[.!?](?=\s|$)');
  static final _stopClause = RegExp(r'[，、,;；：:]+');
  static final _stopSpace = RegExp(r'\s');

  final StringBuffer _block = StringBuffer();
  final StringBuffer _line = StringBuffer();
  var _inFence = false;
  var _inStructured = false;
  var _aborted = false;

  bool get aborted => _aborted;
  bool get inCode => _inFence;
  String get pending => '${_block.toString()}${_line.toString()}';

  List<String> push(String delta) {
    if (_aborted || delta.isEmpty) return const [];
    final out = <String>[];
    for (var i = 0; i < delta.length; i++) {
      final ch = delta[i];
      if (ch == '\r') continue;
      if (ch == '\n') {
        _commitLine(out);
      } else {
        _line.write(ch);
      }
    }
    _softSplitCurrentLine(out);
    return out;
  }

  void _commitLine(List<String> out) {
    final rawLine = _line.toString();
    _line.clear();
    final trimmed = rawLine.trim();

    if (trimmed.startsWith('```')) {
      _appendLine(rawLine);
      _inFence = !_inFence;
      if (!_inFence && enabled) {
        _flushBlock(out);
      }
      return;
    }

    if (_inFence) {
      _appendLine(rawLine);
      return;
    }

    if (voiceLine.hasMatch(trimmed)) {
      _flushBlock(out);
      out.add(trimmed);
      return;
    }

    if (!enabled) {
      _appendLine(rawLine);
      return;
    }

    // Blank line ends any active structured block or prose buffer.
    if (trimmed.isEmpty) {
      if (_block.isNotEmpty) _flushBlock(out);
      return;
    }

    // Standalone sticker directive flushes previous block and emits directly.
    if (_isExactSticker(trimmed)) {
      if (_block.isNotEmpty) _flushBlock(out);
      _emitWithStickers(trimmed, out);
      return;
    }

    final structured = _isStructuredLine(rawLine);
    if (structured) {
      if (_block.isNotEmpty && !_inStructured) {
        _flushBlock(out);
      }
      _inStructured = true;
      _appendLine(rawLine);
      return;
    }

    // Plain prose line after a structured block (except heading + body).
    if (_inStructured) {
      final prev = _block.toString().trimRight();
      final lastLine = prev.split('\n').last;
      if (_headingRe.hasMatch(lastLine)) {
        // Keep heading paired with its immediate line.
        _appendLine(rawLine);
        _flushBlock(out);
        return;
      }
      _flushBlock(out);
    }

    // Plain conversational line: emit as its own bubble right away.
    _emitWithStickers(rawLine, out);
  }

  void _softSplitCurrentLine(List<String> out) {
    if (!enabled ||
        autoSplitChars <= 0 ||
        _inFence ||
        _inStructured ||
        _block.isNotEmpty) {
      return;
    }
    while (true) {
      final s = _line.toString();
      if (s.length < autoSplitChars ||
          s.trimLeft().toLowerCase().startsWith('[voice:')) {
        return;
      }
      if (_isStructuredLine(s) || s.trimLeft().startsWith('```')) return;
      // Don't cut inside an unclosed `[sticker:...]` or inline backtick span.
      if (_hasUnclosedBracketOrCode(s)) return;
      final cut = _softCut(s);
      if (cut <= 0) return;
      final head = s.substring(0, cut);
      final tail = s.substring(cut);
      _line
        ..clear()
        ..write(tail);
      _emitWithStickers(head, out);
    }
  }

  int _softCut(String s) {
    final from = autoSplitChars;
    if (s.length < from) return 0;
    for (final re in [_stopSentence, _stopClause, _stopSpace]) {
      for (final m in re.allMatches(s)) {
        if (m.end >= from && m.end < s.length) return m.end;
      }
    }
    return s.length >= from * 2 ? from : 0;
  }

  bool _hasUnclosedBracketOrCode(String s) {
    var ticks = 0;
    for (var i = 0; i < s.length; i++) {
      if (s[i] == '`') ticks++;
    }
    if (ticks.isOdd) return true;
    final open = s.lastIndexOf('[');
    final close = s.lastIndexOf(']');
    return open > close;
  }

  bool _isStructuredLine(String line) {
    final t = line.trimLeft();
    if (_listRe.hasMatch(t) || _quoteRe.hasMatch(t) || _headingRe.hasMatch(t)) {
      return true;
    }
    return t.startsWith('|') && t.length > 1 && t.substring(1).contains('|');
  }

  bool _isExactSticker(String trimmed) {
    final m = stickerTokenRe.firstMatch(trimmed);
    return m != null && m.start == 0 && m.end == trimmed.length;
  }

  void _appendLine(String line) {
    if (_block.isNotEmpty) _block.write('\n');
    _block.write(line);
  }

  void _flushBlock(List<String> out) {
    final text = _trim(_block.toString());
    _block.clear();
    _inStructured = false;
    if (text.isEmpty) return;
    if (text.contains('```')) {
      out.add(text);
    } else {
      _emitWithStickers(text, out);
    }
  }

  /// Splits any inline `[sticker: ...]` tokens out into their own segments while
  /// preserving surrounding prose in order.
  void _emitWithStickers(String raw, List<String> out) {
    final text = _trim(raw);
    if (text.isEmpty) return;
    if (!stickerTokenRe.hasMatch(text)) {
      out.add(text);
      return;
    }
    var pos = 0;
    for (final m in stickerTokenRe.allMatches(text)) {
      final before = _trim(text.substring(pos, m.start));
      if (before.isNotEmpty) out.add(before);
      out.add(text.substring(m.start, m.end).trim());
      pos = m.end;
    }
    final after = _trim(text.substring(pos));
    if (after.isNotEmpty) out.add(after);
  }

  void resetForNextPass() {
    if (_aborted) return;
    _block.clear();
    _line.clear();
    _inFence = false;
    _inStructured = false;
  }

  List<String> finish() {
    if (_aborted) return const [];
    final out = <String>[];
    if (_line.isNotEmpty) {
      if (_inFence) {
        _appendLine(_line.toString());
        _line.clear();
      } else {
        _commitLine(out);
      }
    }
    if (_block.isNotEmpty) {
      _flushBlock(out);
    }
    return out;
  }

  List<String> release() {
    if (_aborted) return const [];
    final out = finish();
    _aborted = true;
    return out;
  }

  String abort() {
    final dropped = pending;
    _aborted = true;
    _block.clear();
    _line.clear();
    _inFence = false;
    _inStructured = false;
    return dropped;
  }
}

String _trim(String s) => s.replaceAll(_trimEdges, '');

/// Splits completed text into bubbles without timing, e.g. on message edit.
List<String> splitBubbleText(String text) {
  final splitter = BubbleSplitter();
  return [...splitter.push(text), ...splitter.finish()];
}

final _trimEdges = RegExp(r'^\s+|\s+$');

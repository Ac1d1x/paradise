import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'file_diff.dart';
import 'workspace_paths.dart';

/// A patch the model can act on, already parsed and verified.
///
/// The patch is split into a planning phase and an apply phase on purpose:
/// every path, hunk and write is checked before the user is asked, and only the
/// [apply] closure touches the disk after approval.
class ApplyPatchPlan {
  const ApplyPatchPlan({
    required this.changes,
    required this.diff,
    required this.added,
    required this.removed,
    required this.bytes,
    required this.strategy,
    required this.apply,
  });

  final List<ApplyPatchChange> changes;
  final String diff;
  final int added;
  final int removed;
  final int bytes;
  final String strategy;
  final Future<void> Function() apply;

  bool get created =>
      changes.isNotEmpty && changes.every((change) => change.created);
}

class ApplyPatchChange {
  const ApplyPatchChange({
    required this.modelPath,
    required this.hostPath,
    required this.sourceModelPath,
    required this.sourceHostPath,
    required this.diff,
    required this.added,
    required this.removed,
    required this.bytes,
    required this.strategy,
    required this.created,
    required this.deleted,
    required this.moved,
    required this.writeBytes,
    this.expectedSourceBytes,
    this.expectedTargetAbsent = false,
  });

  /// The path the step row should show. For a move this is the destination.
  final String modelPath;
  final String hostPath;

  /// Null unless this change moves a file.
  final String? sourceModelPath;
  final String? sourceHostPath;

  final String diff;
  final int added;
  final int removed;
  final int bytes;
  final String strategy;
  final bool created;
  final bool deleted;
  final bool moved;

  /// Null for a pure delete.
  final Uint8List? writeBytes;
  final Uint8List? expectedSourceBytes;
  final bool expectedTargetAbsent;
}

class ApplyPatchException implements Exception {
  ApplyPatchException(this.message);
  final String message;
  @override
  String toString() => message;
}

enum _ChangeKind { add, update, delete }

class _PatchFile {
  _PatchFile(this.kind, this.path);
  final _ChangeKind kind;
  final String path;
  String? moveTo;
  final List<_Hunk> hunks = [];
  final List<String> addLines = [];
}

class _Hunk {
  _Hunk();
  String anchor = '';
  int? oldStart;
  bool atEnd = false;
  final List<_PatchLine> lines = [];
}

class _PatchLine {
  const _PatchLine(this.kind, this.text);
  final String kind;
  final String text;
}

class _TextLine {
  const _TextLine(this.text, this.eol);
  final String text;
  final String eol;
}

class _TextDocument {
  const _TextDocument(this.bom, this.lines, this.eol);
  final List<int> bom;
  final List<_TextLine> lines;
  final String eol;

  String get text =>
      '${_decodeBom(bom)}${lines.map((line) => '${line.text}${line.eol}').join()}';

  Uint8List encode() {
    final bytes = <int>[
      ...bom,
      ...utf8.encode(lines.map((line) => '${line.text}${line.eol}').join())
    ];
    return Uint8List.fromList(bytes);
  }
}

/// Prepare a Codex-style patch without writing anything.
Future<ApplyPatchPlan> prepareApplyPatch({
  required WorkspacePaths paths,
  required String patch,
  String? cwd,
  void Function()? checkCancelled,
}) async {
  final parsed = _parsePatch(_unwrapPatch(patch));
  if (parsed.isEmpty) {
    throw ApplyPatchException('the patch contains no file operations');
  }

  final baseCwd = cwd ?? paths.cwd;
  final changes = <ApplyPatchChange>[];
  final touched = <String>{};
  var totalAdded = 0;
  var totalRemoved = 0;
  var totalBytes = 0;
  final strategies = <String>{};
  final diffParts = <String>[];

  for (final operation in parsed) {
    checkCancelled?.call();
    final source = await paths.resolveReal(operation.path, cwd: baseCwd);
    _guardWritable(paths, source);
    if (!touched.add(p.canonicalize(source.hostPath))) {
      throw ApplyPatchException(
          '${source.modelPath} appears more than once in one patch');
    }

    ResolvedPath? target;
    if (operation.moveTo != null) {
      target = await paths.resolveReal(operation.moveTo!, cwd: baseCwd);
      _guardWritable(paths, target);
      if (!touched.add(p.canonicalize(target.hostPath))) {
        throw ApplyPatchException(
            '${target.modelPath} appears more than once in one patch');
      }
      if (p.equals(source.hostPath, target.hostPath)) {
        throw ApplyPatchException('a move must change the path');
      }
    }

    final sourceFile = File(source.hostPath);
    final targetFile = File(target?.hostPath ?? source.hostPath);
    final sourceType =
        await FileSystemEntity.type(source.hostPath, followLinks: false);
    final targetType =
        await FileSystemEntity.type(targetFile.path, followLinks: false);

    switch (operation.kind) {
      case _ChangeKind.add:
        if (sourceType != FileSystemEntityType.notFound) {
          throw ApplyPatchException('${source.modelPath} already exists');
        }
        final document = _addedDocument(operation.addLines);
        final after = document.encode();
        final afterText = document.text;
        final added = operation.addLines.length;
        totalAdded += added;
        totalBytes += after.length;
        final diff = unifiedDiff('', afterText, source.modelPath);
        diffParts.add(diff);
        changes.add(ApplyPatchChange(
          modelPath: source.modelPath,
          hostPath: source.hostPath,
          sourceModelPath: null,
          sourceHostPath: null,
          diff: diff,
          added: added,
          removed: 0,
          bytes: after.length,
          strategy: 'exact',
          created: true,
          deleted: false,
          moved: false,
          writeBytes: after,
          expectedTargetAbsent: true,
        ));
      case _ChangeKind.delete:
        if (sourceType != FileSystemEntityType.file) {
          throw ApplyPatchException(
              '${source.modelPath} is not an existing file');
        }
        final before = await sourceFile.readAsBytes();
        final beforeText = _tryDecode(before);
        final removed = beforeText == null ? 0 : _lineCount(beforeText);
        totalRemoved += removed;
        final diff = beforeText == null
            ? ''
            : unifiedDiff(beforeText, '', source.modelPath);
        if (diff.isNotEmpty) diffParts.add(diff);
        changes.add(ApplyPatchChange(
          modelPath: source.modelPath,
          hostPath: source.hostPath,
          sourceModelPath: null,
          sourceHostPath: null,
          diff: diff,
          added: 0,
          removed: removed,
          bytes: 0,
          strategy: 'exact',
          created: false,
          deleted: true,
          moved: false,
          writeBytes: null,
          expectedSourceBytes: before,
        ));
      case _ChangeKind.update:
        if (sourceType != FileSystemEntityType.file) {
          throw ApplyPatchException(
              '${source.modelPath} is not an existing file');
        }
        if (operation.moveTo != null &&
            targetType != FileSystemEntityType.notFound) {
          throw ApplyPatchException('${target!.modelPath} already exists');
        }
        final before = await sourceFile.readAsBytes();
        final document = _decodeDocument(before, source.modelPath);
        final applied =
            _applyHunks(document, operation.hunks, source.modelPath);
        final after = applied.document.encode();
        final afterText = applied.document.text;
        final beforeText = document.text;
        final primaryPath = target?.modelPath ?? source.modelPath;
        final diff = operation.moveTo == null
            ? unifiedDiff(beforeText, afterText, primaryPath)
            : '--- a/${source.modelPath}\n+++ b/${primaryPath}\n${unifiedDiff(beforeText, afterText, primaryPath).split('\n').skip(2).join('\n')}';
        if (diff.isNotEmpty) diffParts.add(diff);
        totalAdded += applied.added;
        totalRemoved += applied.removed;
        totalBytes += after.length;
        if (applied.strategy.isNotEmpty) strategies.add(applied.strategy);
        changes.add(ApplyPatchChange(
          modelPath: primaryPath,
          hostPath: target?.hostPath ?? source.hostPath,
          sourceModelPath: operation.moveTo == null ? null : source.modelPath,
          sourceHostPath: operation.moveTo == null ? null : source.hostPath,
          diff: diff,
          added: applied.added,
          removed: applied.removed,
          bytes: after.length,
          strategy: applied.strategy,
          created: false,
          deleted: false,
          moved: operation.moveTo != null,
          writeBytes: after,
          expectedSourceBytes: before,
          expectedTargetAbsent: target != null,
        ));
    }
  }

  final strategy = strategies.isEmpty ? 'exact' : strategies.join(',');
  return ApplyPatchPlan(
    changes: changes,
    diff: diffParts.join('\n'),
    added: totalAdded,
    removed: totalRemoved,
    bytes: totalBytes,
    strategy: strategy,
    apply: () => _commit(paths, changes, checkCancelled: checkCancelled),
  );
}

void _guardWritable(WorkspacePaths paths, ResolvedPath path) {
  if (!WorkspacePaths.isWritableZone(path.zone)) {
    throw ApplyPatchException(
        '${path.modelPath} is outside every writable root');
  }
  if (paths.isReadOnlyPath(path.hostPath)) {
    throw ApplyPatchException('${path.modelPath} is read only');
  }
}

String _unwrapPatch(String raw) {
  var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (text.startsWith('\uFEFF')) text = text.substring(1);

  // A model often wraps the whole patch in a markdown fence. Strip only the
  // outer fence, never fences that are part of the file body.
  final fence = RegExp(r'^```[^\n]*\n([\s\S]*?)\n```\s*$');
  final fenced = fence.firstMatch(text);
  if (fenced != null) text = fenced.group(1)!.trim();

  // Heredocs are another common wrapping: cat <<'PATCH' ... PATCH.
  final heredoc = RegExp(
      r'''^(?:cat|tee)\s+[^\n]*<<-?\s*['"]?([A-Za-z_][A-Za-z0-9_]*)['"]?\n([\s\S]*?)\n\1\s*$''');
  final here = heredoc.firstMatch(text);
  if (here != null) text = here.group(2)!.trim();
  return text;
}

List<_PatchFile> _parsePatch(String text) {
  final lines = text.split('\n');
  if (lines.isEmpty || lines.first.trim() != '*** Begin Patch') {
    throw ApplyPatchException('patch must start with *** Begin Patch');
  }
  var end = lines.length;
  for (var i = 1; i < lines.length; i++) {
    if (lines[i].trim() == '*** End Patch') {
      end = i;
      break;
    }
  }
  final out = <_PatchFile>[];
  _PatchFile? current;
  var i = 1;
  while (i < end) {
    final line = lines[i];
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      i++;
      continue;
    }
    if (trimmed.startsWith('*** Add File:')) {
      current =
          _PatchFile(_ChangeKind.add, _sectionPath(trimmed, '*** Add File:'));
      out.add(current);
      i++;
      continue;
    }
    if (trimmed.startsWith('*** Delete File:')) {
      current = _PatchFile(
          _ChangeKind.delete, _sectionPath(trimmed, '*** Delete File:'));
      out.add(current);
      i++;
      continue;
    }
    if (trimmed.startsWith('*** Update File:')) {
      current = _PatchFile(
          _ChangeKind.update, _sectionPath(trimmed, '*** Update File:'));
      out.add(current);
      i++;
      continue;
    }
    if (current == null) {
      throw ApplyPatchException(
          'unexpected line before the first file section: $trimmed');
    }
    if (trimmed.startsWith('*** Move to:') &&
        current.kind == _ChangeKind.update) {
      current.moveTo = _sectionPath(trimmed, '*** Move to:');
      i++;
      continue;
    }
    if (current.kind == _ChangeKind.add) {
      if (trimmed.startsWith('*** ')) {
        throw ApplyPatchException('unexpected section inside an add: $trimmed');
      }
      current.addLines.add(line.startsWith('+') ? line.substring(1) : line);
      i++;
      continue;
    }
    if (current.kind == _ChangeKind.delete) {
      throw ApplyPatchException('a delete section cannot contain body lines');
    }
    if (trimmed.startsWith('@@')) {
      final hunk = _Hunk();
      _parseHunkHeader(trimmed, hunk);
      current.hunks.add(hunk);
      i++;
      continue;
    }
    if (current.hunks.isEmpty) {
      throw ApplyPatchException('update body must start with @@');
    }
    final hunk = current.hunks.last;
    if (trimmed == '*** End of File') {
      hunk.atEnd = true;
      i++;
      continue;
    }
    if (line.isEmpty) {
      // A blank line is an empty common context line. Some models lose the
      // one-character prefix while formatting, so accept it.
      hunk.lines.add(const _PatchLine(' ', ''));
      i++;
      continue;
    }
    final prefix = line[0];
    if (prefix == ' ' || prefix == '+' || prefix == '-') {
      hunk.lines.add(_PatchLine(prefix, line.substring(1)));
      i++;
      continue;
    }
    throw ApplyPatchException('invalid patch line in ${current.path}: $line');
  }
  for (final file in out) {
    if (file.path.isEmpty)
      throw ApplyPatchException('a file section has an empty path');
    if (file.kind == _ChangeKind.add && file.addLines.isEmpty) {
      // An empty added file is legal; keep it.
    }
    if (file.kind == _ChangeKind.update &&
        file.hunks.isEmpty &&
        file.moveTo == null) {
      throw ApplyPatchException(
          '${file.path} has an update section with no change');
    }
  }
  return out;
}

String _sectionPath(String line, String prefix) =>
    line.substring(prefix.length).trim();

void _parseHunkHeader(String line, _Hunk hunk) {
  var rest = line.substring(2).trim();
  final unified =
      RegExp(r'^-\d+(?:,\d+)?\s+\+\d+(?:,\d+)?\s+@@(.*)$').firstMatch(rest);
  if (unified != null) {
    hunk.anchor = unified.group(1)!.trim();
    return;
  }
  // A common form is `@@ -12,3 +12,4 @@`; the numbers are a hint, not a
  // literal line to find. A bare `@@` has no anchor.
  final nums =
      RegExp(r'^-\d+(?:,(\d+))?(?:\s+\+\d+(?:,\d+)?)?\s*$').firstMatch(rest);
  if (nums != null) return;
  if (rest.endsWith('@@')) rest = rest.substring(0, rest.length - 2).trim();
  hunk.anchor = rest;
  final start = RegExp(r'^-(\d+)').firstMatch(line.substring(2).trim());
  hunk.oldStart = int.tryParse(start?.group(1) ?? '');
}

_TextDocument _addedDocument(List<String> lines) {
  return _TextDocument(const [], [
    for (var i = 0; i < lines.length; i++) _TextLine(lines[i], '\n'),
  ], '\n');
}

_TextDocument _decodeDocument(Uint8List bytes, String path) {
  final bom = bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? const [0xEF, 0xBB, 0xBF]
      : const <int>[];
  final body = bom.isEmpty ? bytes : Uint8List.sublistView(bytes, 3);
  late String text;
  try {
    text = utf8.decode(body);
  } on FormatException {
    throw ApplyPatchException(
        '$path is not UTF-8 text; use exec_command for binary files');
  }
  final lines = <_TextLine>[];
  var pos = 0;
  final eolPattern = RegExp(r'\r\n|\n|\r');
  for (final match in eolPattern.allMatches(text)) {
    lines.add(_TextLine(text.substring(pos, match.start), match.group(0)!));
    pos = match.end;
  }
  if (pos < text.length) lines.add(_TextLine(text.substring(pos), ''));
  final counts = <String, int>{};
  for (final line in lines) {
    if (line.eol.isNotEmpty)
      counts.update(line.eol, (n) => n + 1, ifAbsent: () => 1);
  }
  final eol = counts.entries.isEmpty
      ? '\n'
      : (counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key);
  return _TextDocument(bom, lines, eol);
}

String? _tryDecode(Uint8List bytes) {
  try {
    final body = bytes.length >= 3 &&
            bytes[0] == 0xEF &&
            bytes[1] == 0xBB &&
            bytes[2] == 0xBF
        ? Uint8List.sublistView(bytes, 3)
        : bytes;
    return utf8.decode(body);
  } on FormatException {
    return null;
  }
}

String _decodeBom(List<int> bom) =>
    bom.isEmpty ? '' : String.fromCharCodes(bom);

int _lineCount(String text) {
  if (text.isEmpty) return 0;
  return text.split(RegExp(r'\r\n|\n|\r')).length -
      (text.endsWith('\n') || text.endsWith('\r') ? 1 : 0);
}

class _Applied {
  const _Applied(this.document, this.added, this.removed, this.strategy);
  final _TextDocument document;
  final int added;
  final int removed;
  final String strategy;
}

_Applied _applyHunks(_TextDocument document, List<_Hunk> hunks, String path) {
  final lines = [...document.lines];
  var cursor = 0;
  var added = 0;
  var removed = 0;
  var bestLevel = 0;
  for (final hunk in hunks) {
    final oldLines = [
      for (final line in hunk.lines)
        if (line.kind != '+') line.text,
    ];
    int? start;
    var level = 0;
    if (oldLines.isEmpty) {
      start = hunk.atEnd ? lines.length : _hintIndex(lines, hunk, cursor);
      if (start == null) {
        throw ApplyPatchException(
            'cannot place an insertion in $path without context or *** End of File');
      }
    } else {
      final match = _match(lines, oldLines, hunk, cursor, path);
      start = match.$1;
      level = match.$2;
    }
    bestLevel = math.max(bestLevel, level);
    final replacement = <_TextLine>[];
    var oldAt = start;
    for (final patchLine in hunk.lines) {
      if (patchLine.kind == ' ') {
        // Context comes from the file, not from the patch spelling: that is
        // what preserves indentation and mixed line endings.
        replacement.add(lines[oldAt]);
        oldAt++;
      } else if (patchLine.kind == '-') {
        oldAt++;
        removed++;
      } else {
        replacement.add(
            _TextLine(patchLine.text, _addedEol(lines, oldAt, document.eol)));
        added++;
      }
    }
    final consumed = hunk.lines.where((line) => line.kind != '+').length;
    lines.replaceRange(start, start + consumed, replacement);
    cursor = start + replacement.length;
  }
  _normalizeFinalEol(lines, document);
  return _Applied(
    _TextDocument(document.bom, lines, document.eol),
    added,
    removed,
    _levelName(bestLevel),
  );
}

String _addedEol(List<_TextLine> lines, int at, String fallback) {
  if (at < lines.length && lines[at].eol.isNotEmpty) return lines[at].eol;
  if (at > 0 && lines[at - 1].eol.isNotEmpty) return lines[at - 1].eol;
  return fallback;
}

void _normalizeFinalEol(List<_TextLine> lines, _TextDocument original) {
  if (lines.isEmpty) return;
  final originalFinal =
      original.lines.isNotEmpty && original.lines.last.eol.isNotEmpty;
  final last = lines.removeLast();
  lines.add(_TextLine(last.text,
      originalFinal ? (last.eol.isEmpty ? original.eol : last.eol) : ''));
}

int? _hintIndex(List<_TextLine> lines, _Hunk hunk, int cursor) {
  if (hunk.atEnd) return lines.length;
  final anchor = hunk.anchor.trim();
  if (anchor.isNotEmpty) {
    for (var i = cursor; i < lines.length; i++) {
      if (_normalized(lines[i].text, 4).contains(_normalized(anchor, 4)))
        return i + 1;
    }
  }
  if (hunk.oldStart != null && hunk.oldStart! > 0) {
    return (hunk.oldStart! - 1).clamp(cursor, lines.length);
  }
  return lines.length;
}

(int, int) _match(
  List<_TextLine> lines,
  List<String> oldLines,
  _Hunk hunk,
  int cursor,
  String path,
) {
  final limit = hunk.atEnd
      ? lines.length - oldLines.length
      : lines.length - oldLines.length;
  if (limit >= 0) {
    final starts = <int>[];
    if (hunk.anchor.isNotEmpty || hunk.oldStart != null) {
      final hint = _hintIndex(lines, hunk, cursor);
      if (hint != null) starts.add(hint.clamp(cursor, math.max(cursor, limit)));
    }
    for (var i = cursor; i <= limit; i++) {
      if (!starts.contains(i)) starts.add(i);
    }
    for (var level = 0; level <= 4; level++) {
      final hits = <int>[];
      for (final i in starts) {
        if (_sameAt(lines, i, oldLines, level)) hits.add(i);
        // Exact matches are allowed to be the first one; fuzzy matches must be
        // unambiguous only at the loosest level below.
      }
      if (hits.isEmpty) continue;
      if (level < 4) {
        final inOrder = hits
            .where((i) => i >= cursor && (!hunk.atEnd || i == limit))
            .toList();
        if (inOrder.isNotEmpty) return (inOrder.first, level);
      } else if (hits.length == 1) {
        return (hits.single, level);
      } else {
        throw ApplyPatchException(
            'the patch matches more than one place in $path; add more context');
      }
    }
  }
  throw ApplyPatchException(
      'the patch does not match $path.\n${_nearest(lines, oldLines)}');
}

bool _sameAt(List<_TextLine> lines, int start, List<String> wanted, int level) {
  if (start < 0 || start + wanted.length > lines.length) return false;
  for (var i = 0; i < wanted.length; i++) {
    if (_normalized(lines[start + i].text, level) !=
        _normalized(wanted[i], level)) {
      return false;
    }
  }
  return true;
}

String _normalized(String line, int level) {
  var value = line;
  if (level >= 1) value = value.replaceFirst(RegExp(r'[ \t]+$'), '');
  if (level >= 2) value = value.trim();
  if (level >= 3) {
    value = value
        .replaceAll('\u00A0', ' ')
        .replaceAll('\u200B', '')
        .replaceAll('\u202F', ' ')
        .replaceAll('\u3000', ' ')
        .replaceAll(RegExp(r'[“”„‟]'), '"')
        .replaceAll(RegExp(r'[‘’‚‛]'), "'")
        .replaceAll(RegExp(r'[‐‑‒–—―]'), '-')
        .trim();
  }
  if (level >= 4) value = value.replaceAll(RegExp(r'\s+'), '');
  return value;
}

String _levelName(int level) => switch (level) {
      0 => 'exact',
      1 => 'line-trimmed',
      2 => 'trimmed',
      3 => 'unicode-normalized',
      4 => 'inline-whitespace',
      _ => 'exact',
    };

String _nearest(List<_TextLine> lines, List<String> wanted) {
  if (wanted.isEmpty || lines.isEmpty) return 'Nearest lines: (file is empty)';
  final needle = _normalized(wanted.join('\n'), 4);
  var best = 0;
  var bestScore = -1;
  final window = math.max(1, wanted.length);
  for (var i = 0; i <= lines.length - 1; i++) {
    final end = math.min(lines.length, i + window);
    final candidate = _normalized(
        lines.sublist(i, end).map((line) => line.text).join('\n'), 4);
    final score = _commonPrefixScore(needle, candidate);
    if (score > bestScore) {
      bestScore = score;
      best = i;
    }
  }
  final from = math.max(0, best - 2);
  final to = math.min(lines.length, best + window + 2);
  final out = StringBuffer('Nearest lines:');
  for (var i = from; i < to; i++) {
    out.writeln('\n${i + 1}${i == best ? ' >' : '  '}| ${lines[i].text}');
  }
  return out.toString();
}

int _commonPrefixScore(String a, String b) {
  final max = math.min(a.length, b.length);
  var i = 0;
  while (i < max && a.codeUnitAt(i) == b.codeUnitAt(i)) {
    i++;
  }
  return i;
}

Future<void> _commit(WorkspacePaths paths, List<ApplyPatchChange> changes,
    {void Function()? checkCancelled}) async {
  checkCancelled?.call();
  Future<void> verify(String model, String host) async {
    final current = await paths.resolveReal(model);
    _guardWritable(paths, current);
    if (!p.equals(current.hostPath, host)) {
      throw ApplyPatchException('Path changed during review: $model');
    }
  }

  Future<void> verifyOriginal(ApplyPatchChange change) async {
    checkCancelled?.call();
    await verify(change.modelPath, change.hostPath);
    if (change.moved) {
      await verify(change.sourceModelPath!, change.sourceHostPath!);
    }
    if (change.expectedTargetAbsent &&
        await FileSystemEntity.type(change.hostPath, followLinks: false) !=
            FileSystemEntityType.notFound) {
      throw ApplyPatchException(
          '${change.modelPath} changed after the patch was reviewed');
    }
    if (change.expectedSourceBytes case final expected?) {
      final path = change.sourceHostPath ?? change.hostPath;
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw ApplyPatchException(
            '${change.modelPath} changed after the patch was reviewed');
      }
      final current = await File(path).readAsBytes();
      if (!_sameBytes(current, expected)) {
        throw ApplyPatchException(
            '${change.modelPath} changed after the patch was reviewed');
      }
    }
  }

  final nonce = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final staged = <_Staged>[];
  final createdDirs = <Directory>[];

  Future<void> ensureParent(String hostPath) async {
    final parent = Directory(p.dirname(hostPath));
    if (await parent.exists()) return;
    final missing = <Directory>[];
    var current = parent;
    while (!await current.exists()) {
      missing.add(current);
      final up = current.parent;
      if (p.equals(up.path, current.path)) break;
      current = up;
    }
    await parent.create(recursive: true);
    createdDirs.addAll(missing);
  }

  try {
    for (var i = 0; i < changes.length; i++) {
      final change = changes[i];
      await verifyOriginal(change);
      final item = _Staged(change);
      if (change.writeBytes != null) {
        await ensureParent(change.hostPath);
        final temp = '${change.hostPath}.paradise-$nonce-$i.new';
        await File(temp).create(exclusive: true);
        staged.add(item);
        await File(temp).writeAsBytes(change.writeBytes!, flush: true);
      } else {
        staged.add(item);
      }
    }

    // Back up every original before replacing anything. All content has been
    // written to sibling staging files by this point.
    for (final item in staged) {
      final change = item.change;
      await verifyOriginal(change);
      if (change.sourceHostPath != null) {
        await File(change.sourceHostPath!)
            .rename(item.backupPath(nonce, changes.indexOf(change)));
        item.backedUp = true;
      } else if (!change.created) {
        await File(change.hostPath)
            .rename(item.backupPath(nonce, changes.indexOf(change)));
        item.backedUp = true;
      }
    }
    for (final item in staged) {
      final change = item.change;
      if (change.writeBytes != null) {
        checkCancelled?.call();
        await verify(change.modelPath, change.hostPath);
        if (await FileSystemEntity.type(change.hostPath, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw ApplyPatchException('Destination changed during review');
        }
        await File(item.newPath(nonce, changes.indexOf(change)))
            .rename(change.hostPath);
        item.installed = true;
      }
    }
  } catch (error) {
    // Roll back in reverse order. A failed preflight never reaches this point;
    // this is for a rename/write that fails halfway through a commit.
    for (final item in staged.toList().reversed) {
      final index = changes.indexOf(item.change);
      final backup = File(item.backupPath(nonce, index));
      final newFile = File(item.newPath(nonce, index));
      try {
        await verify(item.change.modelPath, item.change.hostPath);
        if (item.change.writeBytes != null && await newFile.exists()) {
          await newFile.delete();
        }
      } catch (_) {}
      if (item.installed) {
        try {
          await verify(item.change.modelPath, item.change.hostPath);
          final target = File(item.change.hostPath);
          if (await target.exists()) await target.delete();
        } catch (_) {}
      }
      try {
        if (item.backedUp && await backup.exists()) {
          final original = item.change.sourceHostPath ?? item.change.hostPath;
          await verify(
              item.change.sourceModelPath ?? item.change.modelPath, original);
          if (await FileSystemEntity.type(original, followLinks: false) ==
              FileSystemEntityType.notFound) {
            await backup.rename(original);
          }
        }
      } catch (_) {}
    }
    for (final dir in createdDirs.toSet().toList().reversed) {
      try {
        if (await dir.exists() && await dir.list().isEmpty) await dir.delete();
      } catch (_) {}
    }
    throw ApplyPatchException('patch could not be committed: $error');
  }
  // Once installed, cleanup errors must never initiate a partial rollback.
  for (final (index, item) in staged.indexed) {
    if (!item.backedUp) continue;
    try {
      final change = item.change;
      await verify(change.sourceModelPath ?? change.modelPath,
          change.sourceHostPath ?? change.hostPath);
      await File(item.backupPath(nonce, index)).delete();
    } catch (_) {}
  }
}

bool _sameBytes(List<int> first, List<int> second) {
  if (first.length != second.length) return false;
  for (var i = 0; i < first.length; i++) {
    if (first[i] != second[i]) return false;
  }
  return true;
}

class _Staged {
  _Staged(this.change);
  final ApplyPatchChange change;
  bool backedUp = false;
  bool installed = false;

  String newPath(String nonce, int index) =>
      '${change.hostPath}.paradise-$nonce-$index.new';
  String backupPath(String nonce, int index) =>
      '${change.sourceHostPath ?? change.hostPath}.paradise-$nonce-$index.bak';
}

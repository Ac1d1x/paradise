import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../core/anim.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/workspace/workspace_metadata.dart';
import '../../l10n/x.dart';

/// The body of a trace row for a workspace tool.
///
/// Split from [TraceView] because the two have nothing in common beyond the
/// card they sit in: an MCP row is JSON in and JSON out, a file row is a path,
/// a diff and a chip. Keeping them apart stops the generic panel growing a
/// branch for every tool the workspace ever grows.
///
/// Reads only what is on the row. Nothing here talks to the store, which is
/// what lets the row be laid out in a test with a hand-built message.
class WsTraceBody extends StatelessWidget {
  const WsTraceBody({super.key, required this.meta, required this.result, required this.running, this.onOpenFile});

  final WorkspaceToolMeta meta;

  /// What the model was told. Kept, and shown collapsed, because a refusal is
  /// only half the story without it.
  final String result;

  final bool running;

  /// Opens the preview for a model path. Null when there is nothing to open,
  /// which is the case for a row about a file the app cannot reach.
  final void Function(String modelPath)? onOpenFile;

  Color _addColor(Pal p) => p.dark ? const Color(0xFF3FB950) : p.jade;

  bool get _hasCounts => meta.added != 0 || meta.removed != 0 || (meta.strategy.isNotEmpty && meta.strategy != 'exact');

  // One rhythm for every block inside the card: same radius, same inner
  // padding, same 8px gap between sections.
  static const _blockPad = EdgeInsets.symmetric(horizontal: 10, vertical: 8);
  static const _blockRadius = BorderRadius.all(Radius.circular(12));
  static const _gap = SizedBox(height: 8);

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final mono = TextStyle(color: p.msg, fontSize: 12, height: 1.45, fontFamily: 'monospace', decoration: TextDecoration.none);
    final showDiff = meta.diff.isNotEmpty;
    final showChips = !showDiff && (meta.files.length > 1 || meta.bytes > 0 || meta.count > 0 || meta.lines > 0);
    final top = meta.path.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (top) _pathLine(p, mono),
      if (showDiff) ...[
        if (top) _gap,
        if (_hasCounts) ...[_counts(p), const SizedBox(height: 8)],
        _diff(p, mono),
      ] else if (showChips) ...[
        if (top) _gap,
        _chips(context, p),
      ],
      if (result.isNotEmpty || running) ...[
        if (top || showDiff || showChips) _gap,
        _resultBox(p, mono),
      ],
    ]);
  }

  Widget _pathLine(Pal p, TextStyle mono) => Container(
        padding: _blockPad,
        decoration: BoxDecoration(color: p.selector, borderRadius: _blockRadius),
        child: Row(children: [
          TgIcon(meta.created ? Ic.plus : Ic.file, color: meta.created ? p.accent : p.subtitle, size: 16, stroke: 1.85),
          const SizedBox(width: 7),
          Expanded(child: Text(meta.path, maxLines: 2, overflow: TextOverflow.ellipsis, style: mono.copyWith(color: p.textIn))),
        ]),
      );

  Widget _counts(Pal p) => Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (meta.added != 0) _countText('+${meta.added}', _addColor(p)),
          if (meta.removed != 0) _countText('−${meta.removed}', p.danger),
          if (meta.strategy.isNotEmpty && meta.strategy != 'exact') _countText(meta.strategy, p.subtitle),
        ],
      );

  Widget _countText(String text, Color color) => Text(
        text,
        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600, fontFamily: 'monospace', decoration: TextDecoration.none),
      );

  Widget _diff(Pal p, TextStyle mono) {
    final lines = [
      for (final l in const LineSplitter().convert(meta.diff))
        if (!l.startsWith('--- ') && !l.startsWith('+++ ') && !l.startsWith('@@')) l,
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    final add = _addColor(p);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: p.codeIn, borderRadius: _blockRadius),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final line in lines)
                Container(
                  color: line.startsWith('+')
                      ? add.withValues(alpha: p.dark ? .16 : .10)
                      : (line.startsWith('-') ? p.danger.withValues(alpha: p.dark ? .16 : .10) : null),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1.5),
                  child: Text(
                    line,
                    style: mono.copyWith(
                      color: line.startsWith('+') ? add : (line.startsWith('-') ? p.danger : p.msg),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Tappable chips for what the tool touched. Only shown when there is more
  /// than one, or when there is a count to report; a single file is already
  /// named by the path line above and a chip would repeat it.
  Widget _chips(BuildContext context, Pal p) {
    final files = meta.files.take(12).toList();
    final bits = <String>[
      if (meta.lines > 0) '${meta.lines} lines',
      if (meta.count > 0) '${meta.count} files',
      if (meta.bytes > 0) _bytes(meta.bytes),
    ];
    final showChipRow = files.isNotEmpty || meta.files.length > files.length || meta.truncated;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (showChipRow)
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final f in files)
              Tap(
                onTap: onOpenFile == null ? null : () => onOpenFile!(f.modelPath),
                scale: .96,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 210),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: p.selector, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    f.modelPath.split('/').last,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.textIn, fontSize: 12, fontFamily: 'monospace', decoration: TextDecoration.none),
                  ),
                ),
              ),
            if (meta.files.length > files.length) _plain('+${meta.files.length - files.length}', p),
            if (meta.truncated) _plain('+', p),
          ],
        ),
      if (showChipRow && bits.isNotEmpty) const SizedBox(height: 6),
      if (bits.isNotEmpty) _summary(bits, p),
    ]);
  }

  Widget _summary(List<String> bits, Pal p) => Text(bits.join(L10n.current.listSep), style: TextStyle(color: p.subtitle, fontSize: 12, height: 1.3, decoration: TextDecoration.none));

  Widget _plain(String text, Pal p) => Text(text, style: TextStyle(color: p.subtitle, fontSize: 12, decoration: TextDecoration.none));

  Widget _resultBox(Pal p, TextStyle mono) {
    final bad = meta.status == 'denied' || meta.status == 'error';
    return Container(
      width: double.infinity,
      padding: _blockPad,
      decoration: BoxDecoration(
        color: bad ? p.danger.withValues(alpha: p.dark ? .14 : .08) : p.codeIn,
        borderRadius: _blockRadius,
      ),
      child: Text(
        result.isEmpty ? '…' : result,
        maxLines: 6,
        overflow: TextOverflow.ellipsis,
        style: mono.copyWith(color: bad ? p.danger : p.msg, fontSize: 12, height: 1.4),
      ),
    );
  }

  static String _bytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  /// The row title for a workspace tool. A raw tool name reads as a log line;
  /// "Write, notes/report.md" reads as what happened.
  static String titleFor(WorkspaceToolMeta meta, String fallback) {
    if (meta.status == 'denied') return 'refused';
    final name = switch (meta.tool) {
      'exec_command' => 'Run',
      'write_stdin' => 'Stdin',
      'apply_patch' => 'Patch',
      'view_image' => 'Image',
      _ => fallback,
    };
    if (meta.path.isEmpty) return name;
    return '$name${L10n.current.listSep}${meta.path.split('/').last}';
  }
}

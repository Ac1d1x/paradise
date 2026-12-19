import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../data/workspace/workspace_metadata.dart';
import '../data/workspace/workspace_paths.dart';
import '../l10n/x.dart';
import 'bubble.dart' show mdBlocks;
import 'tg_cells.dart';
import 'workspace/file_preview_page.dart';
import 'workspace/ws_trace_body.dart';

// One step of the model's work, drawn in the chat stream where it happened: a
// stretch of reasoning, or a tool call with what it got back. The shape follows
// the timeline steps in Kelivo, RikkaHub and Cherry Studio, but the skin is
// Telegram's incoming bubble: the same fill, radius and soft shadow, sitting on
// the bubble column at 12 from the edge. Consecutive steps share one surface
// with a hairline rail and a bare glyph node; day, night and wallpaper accents
// all repaint it through the palette.
//
// Collapsed it is one line. While the step is still running it opens by itself
// and follows the tail, so thinking is watchable without a single tap. The
// chase yields to the reader: scroll up inside a running preview and it stops
// chasing until the tail is reached again, so a long output can be read.

/// How tall the running preview is, roughly six lines of small text.
const _previewH = 108.0;

class TraceView extends StatefulWidget {
  const TraceView({super.key, this.revision, required this.msg, this.linkedAbove = false, this.linkedBelow = false, this.titleKey, this.panelKey});

  final Listenable? revision;
  final Msg msg;

  /// the rail is drawn on both sides of a run of consecutive steps
  final bool linkedAbove;
  final bool linkedBelow;

  /// the layout test measures the title against a bubble, and the open body
  /// against the row, with these two
  final Key? titleKey;
  final Key? panelKey;

  @override
  State<TraceView> createState() => _TraceViewState();
}

class _TraceViewState extends State<TraceView> {
  /// null means the row follows the step: a preview while it runs, folded away
  /// once it is done. A tap pins it the other way and it stays that way.
  bool? _pinned;
  String? _seen;
  Timer? _tick;
  final ScrollController _win = ScrollController();
  final ValueNotifier<int> _pulse = ValueNotifier<int>(0);

  /// Whether the running preview should keep chasing its tail. It starts on, a
  /// hand that scrolls away from the tail parks it, and landing back on the
  /// tail turns it on again. A plain field on purpose: it paints nothing, so
  /// flipping it never needs a rebuild.
  bool _stick = true;

  bool get _running => widget.msg.data['state'] == 'run';
  bool get _tool => widget.msg.data['type'] == 'tool';
  bool get _bad => widget.msg.data['state'] == 'err';

  /// The chat list hands the very same Msg instance back on every rebuild, so
  /// comparing the old widget against the new one would always read as
  /// unchanged. What this row last acted on is kept here instead.
  String get _state => '${widget.msg.data['state']}';

  bool get _open => (_pinned ?? _running) && _body.isNotEmpty;

  /// How long the step took, or how long it has been running. A row that never
  /// finished (an abort mid think) reports the time it did take.
  int get _ms {
    final done = widget.msg.data['ms'] as int?;
    if (done != null) return done;
    final t0 = widget.msg.data['t0'] as int? ?? DateTime.now().millisecondsSinceEpoch;
    return DateTime.now().millisecondsSinceEpoch - t0;
  }

  String get _args {
    final raw = widget.msg.data['args'];
    if (raw is! Map || raw.isEmpty) return '';
    return const JsonEncoder.withIndent('  ').convert(raw);
  }

  String get _result => '${widget.msg.data['result'] ?? ''}';

  String get _think => '${widget.msg.data['body'] ?? ''}';

  /// The workspace half of a step row, or null for every other tool. Parsed
  /// from the row rather than passed in, because the row is persisted and a
  /// conversation opened tomorrow must render the same way it did today.
  WorkspaceToolMeta? get _ws {
    if (!_tool) return null;
    final raw = widget.msg.data['ws'];
    return raw is Map ? WorkspaceToolMeta.fromJson(Map<String, dynamic>.from(raw)) : null;
  }

  /// What the expanded card would show. A step with nothing in it does not get
  /// a chevron, tapping it would open an empty box.
  String get _body => _tool ? (_ws == null ? '$_args$_result' : (_ws!.path + _ws!.diff + _ws!.count.toString())) : _think;

  @override
  void initState() {
    super.initState();
    widget.revision?.addListener(_changed);
    _seen = _state;
    _sync();
  }

  @override
  void didUpdateWidget(covariant TraceView old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision) {
      old.revision?.removeListener(_changed);
      widget.revision?.addListener(_changed);
    }
    _transition();
  }

  void _changed() {
    if (mounted) setState(_transition);
  }

  void _transition() {
    if (_seen == _state) {
      _follow();
      return;
    }
    _seen = _state;
    _sync();
    // a step that just finished folds itself away, unless the user pinned it
    // open because they wanted to read the whole thing
    if (!_running) _pinned = null;
  }

  /// The clock only ticks while the step runs, a finished row needs no timer.
  void _sync() {
    _tick?.cancel();
    _tick = null;
    if (_running) {
      // a fresh run starts on the tail; the reader takes over from there
      _stick = true;
      _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!mounted) return;
        _pulse.value++;
        _follow();
      });
    }
  }

  /// Keeps the tail of a running step in view, the same way a streaming bubble
  /// keeps its own tail at the bottom — until the reader takes over. A hand
  /// that scrolls off the tail parks the chase, so a long output can be read
  /// while the step is still running instead of being dragged back down every
  /// tick. Landing on the tail again hands control straight back.
  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_win.hasClients) return;
      if (_stick) _win.jumpTo(_win.position.maxScrollExtent);
    });
  }

  /// The handoff between the tail chase and the reader. Only gestures count:
  /// a drag carries its pointer details, a fling ends with the position where
  /// the finger left it. Content growing under a pinned position corrects
  /// silently during layout and dispatches nothing, so streaming never reads
  /// as a scroll and the chase keeps its place at the tail.
  bool _onPreviewScroll(ScrollNotification n) {
    if (n.depth != 0) return false; // the diff view scrolls inside the card
    final hand = (n is ScrollUpdateNotification && n.dragDetails != null) || n is ScrollEndNotification;
    if (hand) _stick = (n.metrics.maxScrollExtent - n.metrics.pixels) <= 8;
    return false;
  }

  @override
  void dispose() {
    _tick?.cancel();
    widget.revision?.removeListener(_changed);
    _pulse.dispose();
    _win.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final body = _body;
    final open = _open;
    final linkedTop = widget.linkedAbove;
    final linkedBottom = widget.linkedBelow;
    // 12 is the visual left edge of an incoming Telegram bubble (4 row margin
    // plus the 8 the bubble path leaves for its tail). The trace card sits on
    // that same column, with the bubble's own fill, radius and soft shadow, so
    // the two kinds of row read as one conversation.
    final radius = BorderRadius.vertical(
      top: Radius.circular(linkedTop ? 0 : 17),
      bottom: Radius.circular(linkedBottom ? 0 : 17),
    );
    final content = Stack(
      children: [
        // The rail below the icon has to cross the open panel too, or an
        // expanded middle step leaves a break before the next card. The
        // line sits in the 35px gutter, clear of the body column.
        if (linkedBottom)
          Positioned(
            left: 18.5,
            top: 42,
            bottom: 0,
            width: 1,
            child: ColoredBox(color: _rail(p)),
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 10 + 18 + 7 = 35 inside the card, so the title lands at 47
            // from the screen edge, matching the header's shipped geometry.
            Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: _header(p, body)),
            // The panel key stays on the full-width wrapper at the card edge
            // so the layout test keeps its 12px anchor; the body itself
            // starts at the same 35px column as the title.
            TgExpandable(
              expanded: open,
              child: Padding(
                key: widget.panelKey,
                padding: const EdgeInsets.only(bottom: 10),
                child: SizedBox(
                  width: double.infinity,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 35, right: 10),
                    child: _panel(p),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
    final linked = linkedTop || linkedBottom;
    // A standalone row keeps the bubble's soft shadow. Linked rows share one
    // continuous surface instead: the tail paints one pixel past its bounds
    // under the next card, so no background seam (or shadow line) can show
    // between consecutive steps.
    final card = linked
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                bottom: linkedBottom ? -1 : 0,
                child: DecoratedBox(decoration: BoxDecoration(color: p.inBubble, borderRadius: radius)),
              ),
              content,
            ],
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              color: p.inBubble,
              borderRadius: radius,
              boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 1, offset: Offset(0, 1))],
            ),
            child: ClipRRect(borderRadius: radius, child: content),
          );
    return Padding(
      padding: EdgeInsets.only(top: linkedTop ? 0 : 5, left: 12, right: 12, bottom: linkedBottom ? 0 : 5),
      child: card,
    );
  }

  Color _rail(Pal p) => p.subtitle.withValues(alpha: p.dark ? .26 : .20);

  Widget _header(Pal p, String body) {
    final glyph = _bad ? p.danger : (_running ? p.accent : p.subtitle);
    final rail = _rail(p);
    final meta = _meta(p);
    return Tap(
      onTap: body.isEmpty ? null : _toggle,
      child: SizedBox(
        height: 42,
        child: Row(children: [
          // the rail: a bare glyph node with a hairline reaching the steps
          // above and below, so a run of them reads as one timeline
          SizedBox(
            width: 18,
            child: Column(children: [
              if (widget.linkedAbove) Expanded(child: Center(child: Container(width: 1, color: rail))) else const Spacer(),
              SizedBox(width: 18, height: 18, child: Center(child: TgIcon(_icon(), color: glyph, size: 18, stroke: 1.85))),
              if (widget.linkedBelow) Expanded(child: Center(child: Container(width: 1, color: rail))) else const Spacer(),
            ]),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Row(children: [
              Expanded(
                child: Text(_title(), key: widget.titleKey, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.title, fontSize: 15, height: 1.25, fontWeight: FontWeight.w500, decoration: TextDecoration.none)),
              ),
              if (meta != null) ...[const SizedBox(width: 8), meta],
              if (body.isNotEmpty) ...[
                const SizedBox(width: 6),
                AnimatedRotation(
                  duration: const Duration(milliseconds: 220),
                  curve: TgCurves.easeOut,
                  turns: _open ? .5 : 0,
                  child: TgIcon(Ic.chevron, color: p.subtitle, size: 16, stroke: 2),
                ),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  void _toggle() {
    setState(() => _pinned = !_open);
    // an opened preview starts on the tail, the same auto-chase a step that
    // opens by itself gets
    _stick = true;
    _follow();
  }

  /// The body under the header. While the step runs it is a clipped window onto
  /// the tail, so a long think never pushes the answer off screen.
  Widget _panel(Pal p) {
    final mono = _args.isNotEmpty;
    final style = TextStyle(color: p.textIn, fontSize: mono ? 12.5 : 14, height: 1.42, fontFamily: mono ? 'monospace' : null, decoration: TextDecoration.none);
    // reasoning and results are model text, so they read through the same
    // markdown lens the bubbles use; the code blocks a shell run prints belong
    // in fences, not in backtick soup
    Widget body(String text) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: mdBlocks(context, text, style, p.codeIn, p.accent, 0, streaming: _running),
        );
    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (_ws != null)
        WsTraceBody(meta: _ws!, result: _result, running: _running, onOpenFile: _openWsFile)
      else if (_tool) ...[
        if (_args.isNotEmpty) ...[
          _tag(p, L10n.current.traceArguments),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: p.codeIn, borderRadius: BorderRadius.circular(12)),
            child: Text(_args, style: style.copyWith(color: p.textIn)),
          ),
        ],
        if (_result.isNotEmpty || _running) ...[
          if (_args.isNotEmpty) const SizedBox(height: 10),
          _tag(p, L10n.current.traceResult),
          body(_result.isEmpty ? '…' : _result),
        ],
      ] else
        body(_think.isEmpty ? '…' : _think),
    ]);

    if (!_running) return content;
    // the running preview is a plain clipped window: the scroll view crops the
    // content at its own edge with no fade, so streaming text lands at the tail
    // fully opaque instead of dissolving in at the bottom of the mask
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: _previewH),
      child: NotificationListener<ScrollNotification>(
        onNotification: _onPreviewScroll,
        child: SingleChildScrollView(controller: _win, physics: const ClampingScrollPhysics(), child: content),
      ),
    );
  }

  Widget _tag(Pal p, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Text(text, style: TextStyle(color: p.subtitle, fontSize: 11, height: 1.2, fontWeight: FontWeight.w600, letterSpacing: .2, decoration: TextDecoration.none)),
      );

  Color _okColor(Pal p) => p.dark ? p.sentCheck : p.jade;

  Widget? _meta(Pal p) {
    final l = L10n.current;
    if (_bad) return _metaLine(Ic.info, p.danger, l.traceFailed, p.danger);
    if (_running) {
      return ValueListenableBuilder<int>(
        valueListenable: _pulse,
        builder: (_, __, ___) => Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 14, height: 10, child: FittedBox(fit: BoxFit.contain, child: TypingDots(color: p.accent))),
          const SizedBox(width: 4),
          Text(traceSeconds(_ms), style: TextStyle(color: p.subtitle, fontSize: 12, height: 1.2, decoration: TextDecoration.none)),
        ]),
      );
    }
    if (_tool) return _metaLine(Ic.check2, _okColor(p), traceSeconds(_ms), p.subtitle);
    return null;
  }

  Widget _metaLine(Ic icon, Color iconColor, String text, Color textColor) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TgIcon(icon, color: iconColor, size: 12.5, stroke: 2),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(color: textColor, fontSize: 12, height: 1.2, decoration: TextDecoration.none)),
        ],
      );

  /// 'Thinking…' while it runs, 'Thought for 2.4s' once it is done, and the tool
  /// name with its server for a call. An MCP row names the server because that is
  /// the only place the user can tell which of them was asked.
  String _title() {
    final l = L10n.current;
    if (!_tool) return _running ? l.traceThinkingNow : l.traceThoughtFor(traceSeconds(_ms));
    final ws = _ws;
    if (ws != null) return WsTraceBody.titleFor(ws, '${widget.msg.data['tool'] ?? ''}');
    final name = '${widget.msg.data['tool'] ?? ''}';
    final server = '${widget.msg.data['mcp'] ?? ''}';
    final sep = L10n.current.listSep;
    return server.isEmpty ? name : '$name$sep$server';
  }

  /// Turns a model path from the metadata into a file and opens the preview.
  ///
  /// The row only stores the model path, because that is what belongs in a
  /// persisted chat: a host path would break the moment the app's documents
  /// directory moved, which it does on restore.
  Future<void> _openWsFile(String modelPath) async {
    final store = Store.read(context);
    final chatId = '${widget.msg.data['chatId'] ?? ''}';
    final chat = store.chats.where((c) => c.id == chatId).firstOrNull ?? _nearestBoundChat(store);
    final ctx = chat == null ? null : await store.wsContext(chat);
    if (ctx == null) {
      if (mounted) showBulletin(context, L10n.current.wsPreviewMissing);
      return;
    }
    if (!mounted) return;
    try {
      final resolved = await ctx.paths.resolveReal(modelPath);
      if (!mounted) return;
      await showFilePreview(context, File(resolved.hostPath), title: modelPath.split('/').last);
    } on PathResolutionException {
      if (mounted) showBulletin(context, L10n.current.wsPreviewMissing);
    }
  }

  /// A row rendered from history has no chat of its own, so fall back to the
  /// only workspace that matters for opening a file: the first bound one.
  Chat? _nearestBoundChat(Store store) {
    for (final c in store.chats) {
      if (c.ws.isBound) return c;
    }
    return null;
  }

  Ic _icon() {
    if (!_tool) return Ic.bulb;
    final ws = _ws;
    if (ws != null) return _wsIcon(ws);
    return _toolIcon('${widget.msg.data['tool'] ?? ''}');
  }

  /// A read and a search look different from a write, because the whole point of
  /// the row is whether something on the device changed.
  Ic _wsIcon(WorkspaceToolMeta m) {
    return switch (m.tool) {
      'apply_patch' => Ic.pencil,
      'exec_command' || 'write_stdin' => Ic.terminal,
      'view_image' => Ic.image,
      _ => Ic.file,
    };
  }

  Ic _toolIcon(String name) {
    final n = name.toLowerCase();
    if (n.contains('search')) return Ic.search;
    if (n.contains('fetch') || n.contains('http') || n.contains('url') || n.contains('web')) return Ic.globe;
    if (n.contains('exec') || n.contains('shell') || n.contains('command') || n.contains('terminal') || n.contains('stdin')) return Ic.terminal;
    if (n.contains('apply') || n.contains('patch') || n.contains('edit') || n.contains('write')) return Ic.pencil;
    if (n.contains('image') || n.contains('photo')) return Ic.image;
    if (n.contains('skill') || n.contains('book') || n.contains('read')) return Ic.book;
    if (n.contains('card')) return Ic.chats;
    if (n.contains('remind') || n.contains('time') || n.contains('schedule')) return Ic.clock;
    if (n.contains('ask') || n.contains('question')) return Ic.info;
    if (n.contains('file') || n.contains('folder') || n.contains('dir')) return Ic.file;
    return Ic.gear;
  }
}

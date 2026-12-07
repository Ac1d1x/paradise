import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../core/anim.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart' show Ic, TgIcon;
import '../data/store.dart';
import '../l10n/x.dart';
import 'offline_html_view.dart';

/// Card measurements and render failures, tagged for the device log.
void cardLog(String event, [String detail = '']) {
  debugPrint('ParaCanvas: ${detail.isEmpty ? event : '$event | $detail'}');
}

/// Where a canvas card's content sits on the row. A formula or a drawing is
/// usually narrower than the column, so the model can park it left, right or
/// centered when it is composing several cards into a layout.
enum CardAlign { left, center, right }

/// Reads the tool's `align` argument. Anything unknown falls back to center,
/// so an old message without the field behaves exactly as before.
CardAlign parseCardAlign(Object? v) => switch ('$v'.trim().toLowerCase()) {
      'left' => CardAlign.left,
      'right' => CardAlign.right,
      _ => CardAlign.center,
    };

/// A message the model rendered as a live document instead of a bubble.
///
/// Math is laid out by Flutter. HTML runs in an offline webview and reports
/// its content height to the card.
///
/// The card lies flat on the wallpaper at full column width, and the long
/// press belongs to the rendered thing itself, which is what opens the
/// message menu.
class CanvasCard extends StatefulWidget {
  const CanvasCard({
    super.key,
    required this.source,
    required this.latex,
    this.align = CardAlign.center,
    this.onLongPress,
    this.onFailed,
    this.initialHeight,
    this.onHeight,
  }) : _unavailable = false;

  /// Displays a notice for a historical card whose renderer is unavailable.
  const CanvasCard.unavailable({super.key, this.onLongPress})
      : source = '',
        latex = false,
        align = CardAlign.center,
        onFailed = null,
        initialHeight = null,
        onHeight = null,
        _unavailable = true;

  /// LaTeX math for [latex] cards, html markup otherwise.
  final String source;
  final bool latex;

  final bool _unavailable;

  /// Horizontal placement of the content inside the full width card.
  final CardAlign align;

  /// Fired with the card's screen rect, the anchor the message menu wants.
  final void Function(Rect rect)? onLongPress;

  /// Fired once when the engine could not render the source. The chat marks
  /// the message so the transcript tells the model; the card itself collapses
  /// to a quiet notice.
  final void Function(String error)? onFailed;

  /// Remembered height to use while an HTML card is loading.
  final double? initialHeight;

  /// Reports the card's real height once known, so the chat can remember it
  /// for the next entry and for a restart.
  final void Function(double h)? onHeight;

  @override
  State<CanvasCard> createState() => _CanvasCardState();
}

class _CanvasCardState extends State<CanvasCard> {
  final GlobalKey _gk = GlobalKey();

  Rect _rect() {
    final box = _gk.currentContext!.findRenderObject() as RenderBox;
    final o = box.localToGlobal(Offset.zero);
    return Rect.fromLTWH(o.dx, o.dy, box.size.width, box.size.height);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (widget._unavailable) {
      body = const CanvasNotice();
    } else if (widget.latex) {
      body = MathDoc(
        source: widget.source,
        align: widget.align,
        onFailed: _failed,
        onHeight: widget.onHeight,
      );
    } else {
      body = HtmlDoc(
        source: widget.source,
        align: widget.align,
        onFailed: _failed,
        initialHeight: widget.initialHeight,
        onHeight: widget.onHeight,
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              widget.onLongPress!(_rect());
            },
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: TgCurves.easeOut,
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: _gk,
          width: double.infinity,
          child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2), child: body),
        ),
      ),
    );
  }

  void _failed(String error) {
    widget.onFailed?.call(error);
  }
}

/// The quiet notice a failed card collapses to. The failure itself went to
/// the transcript through [CanvasCard.onFailed].
class CanvasNotice extends StatelessWidget {
  const CanvasNotice({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
            color: p.gray.withAlpha(90),
            borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          TgIcon(Ic.info, color: p.subtitle, size: 13, stroke: 2),
          const SizedBox(width: 6),
          Text(context.l.canvasRenderFailed,
              style: TextStyle(
                  color: p.subtitle,
                  fontSize: 12,
                  height: 1.2,
                  decoration: TextDecoration.none)),
        ]),
      ),
    );
  }
}

/// Display LaTeX math. A bad formula shows a notice and reports the error to
/// the transcript through [MathDoc.onFailed].
class MathDoc extends StatefulWidget {
  const MathDoc({
    super.key,
    required this.source,
    required this.align,
    required this.onFailed,
    this.onHeight,
  });
  final String source;

  /// Horizontal placement inside the full width card.
  final CardAlign align;

  final void Function(String) onFailed;

  /// Reports the real card height (content + padding) once laid out.
  final void Function(double h)? onHeight;

  /// The model often wraps formulas in the delimiters it was taught for chat
  /// math; the engine wants the expression itself.
  String strip(String s) {
    var t = s.trim();
    if (t.length > 4 && t.startsWith(r'$$') && t.endsWith(r'$$')) {
      t = t.substring(2, t.length - 2);
    } else if (t.length > 4 && t.startsWith(r'\[') && t.endsWith(r'\]')) {
      t = t.substring(2, t.length - 2);
    } else if (t.length > 2 && t.startsWith(r'$') && t.endsWith(r'$')) {
      t = t.substring(1, t.length - 1);
    }
    return t.trim();
  }

  @override
  State<MathDoc> createState() => _MathDocState();
}

class _MathDocState extends State<MathDoc> {
  final GlobalKey _contentKey = GlobalKey();
  bool _reportedFailure = false;
  bool _heightReportScheduled = false;
  double? _lastHeight;

  @override
  void didUpdateWidget(covariant MathDoc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        (oldWidget.onHeight == null && widget.onHeight != null)) {
      _lastHeight = null;
    }
    if (oldWidget.source != widget.source) {
      _reportedFailure = false;
    }
  }

  Widget _onError(FlutterMathException error) {
    if (!_reportedFailure) {
      _reportedFailure = true;
      final source = widget.source;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.source != source) return;
        cardLog('math FAILED', error.message);
        widget.onFailed(error.message);
      });
    }
    return const CanvasNotice();
  }

  void _scheduleHeightReport() {
    if (widget.onHeight == null || _heightReportScheduled) return;
    _heightReportScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _heightReportScheduled = false;
      if (!mounted || _reportedFailure) return;
      final box = _contentKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final height = box.size.height + 4;
      if (height == _lastHeight) return;
      _lastHeight = height;
      widget.onHeight?.call(height);
    });
  }

  @override
  Widget build(BuildContext context) {
    _scheduleHeightReport();
    return Align(
      alignment: switch (widget.align) {
        CardAlign.left => Alignment.centerLeft,
        CardAlign.right => Alignment.centerRight,
        CardAlign.center => Alignment.center,
      },
      child: NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          _scheduleHeightReport();
          return false;
        },
        child: SizeChangedLayoutNotifier(
          child: Padding(
            key: _contentKey,
            padding: const EdgeInsets.all(4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Math.tex(
                widget.strip(widget.source),
                mathStyle: MathStyle.display,
                textStyle: TextStyle(
                  color: context.p.dark
                      ? const Color(0xFFE8EAED)
                      : const Color(0xFF1B1B1B),
                  fontSize: context.store.textSize * 1.15,
                ),
                onErrorFallback: _onError,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// html on a canvas card renders in a webview, like it always has: html has no
/// native renderer and needs none — a plain page with no wasm and no workers
/// loads instantly. The page reports its own height through a JS channel so
/// the card grows to fit and scrolls with the list.
class HtmlDoc extends StatefulWidget {
  const HtmlDoc(
      {super.key,
      required this.source,
      required this.align,
      required this.onFailed,
      this.initialHeight,
      this.onHeight});
  final String source;

  /// Horizontal placement inside the full width card.
  final CardAlign align;

  final void Function(String) onFailed;

  /// Height remembered from the last entry, so a re-entered chat starts at
  /// the right size instead of flashing from 90 up.
  final double? initialHeight;

  /// Reports the measured content height (plus card padding) once known.
  final void Function(double h)? onHeight;

  @override
  State<HtmlDoc> createState() => _HtmlDocState();
}

class _HtmlDocState extends State<HtmlDoc> {
  /// Last measured content height by source, so a re-entered chat starts at
  /// the right size while its own webview is still loading.
  static final Map<String, double> _cache = {};

  static String _key(String source, CardAlign align) =>
      '${align.name}|${source.length}|${source.hashCode}';

  double? _height;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _height = _cache[_key(widget.source, widget.align)] ?? widget.initialHeight;
  }

  @override
  void didUpdateWidget(covariant HtmlDoc old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source || old.align != widget.align) {
      _height =
          _cache[_key(widget.source, widget.align)] ?? widget.initialHeight;
      _loaded = false;
    }
  }

  void _onHeight(double height) {
    if (!_loaded) cardLog('html ok', '${height.toStringAsFixed(0)}px');
    _loaded = true;
    final last = _height;
    if (last != null && (height - last).abs() < 0.5) return;
    _cache[_key(widget.source, widget.align)] = height;
    widget.onHeight?.call(height + 4);
    if (mounted) setState(() => _height = height);
  }

  @override
  Widget build(BuildContext context) {
    final head = _cardHead(context.p.dark);
    final alignment = switch (widget.align) {
      CardAlign.left => 'flex-start',
      CardAlign.center => '',
      CardAlign.right => 'flex-end',
    };
    return OfflineHtmlView(
      source: widget.source,
      backgroundColor: const Color(0x00000000),
      fullDocumentHead: head,
      fragmentHead: alignment.isEmpty
          ? head
          : '$head<style>body{display:flex;flex-direction:column;align-items:$alignment;}</style>',
      onHeight: _onHeight,
      onFailed: (error) {
        cardLog('html FAILED', '$error');
        widget.onFailed('$error');
      },
      errorBuilder: (context, error) => const CanvasNotice(),
      wrapView: (view) => SizedBox(
        height: _height ?? widget.initialHeight ?? 90,
        width: double.infinity,
        child: IgnorePointer(child: view),
      ),
    );
  }

  /// A transparent page that reports content height rather than viewport height.
  String _cardHead(bool dark) => '''
<style>
  html,body{margin:0;padding:0;background:transparent;}
  body{color:${dark ? '#e8eaed' : '#1b1b1b'};font-family:-apple-system,Roboto,'Segoe UI','PingFang SC','Noto Sans CJK SC',sans-serif;word-break:break-word;}
</style>
<script>
(function(){
  function post(){
    var body = document.body;
    if (!body) return;
    var height = Math.ceil(body.getBoundingClientRect().height) || body.offsetHeight;
    if (height > 0) window.parent.postMessage({__paraCardH: height}, '*');
  }
  window.addEventListener('load', post);
  document.addEventListener('DOMContentLoaded', function(){
    post();
    if (document.body && typeof ResizeObserver === 'function') {
      new ResizeObserver(post).observe(document.body);
    }
  });
  setTimeout(post, 60);
  setTimeout(post, 400);
})();
</script>''';
}

import 'package:flutter/widgets.dart';

/// Smoothly opens and closes a block of rows.
///
/// The child stays mounted while the height animates, so closing slides shut
/// instead of vanishing in one frame. Once fully collapsed it is removed from
/// the tree, which keeps pages lean and preserves the existing "hidden rows do
/// not exist" behaviour.
class TgExpandable extends StatefulWidget {
  const TgExpandable({
    super.key,
    required this.expanded,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
    this.curve = Curves.easeOutCubic,
    this.reverseCurve = Curves.easeInCubic,
  });

  /// Convenience for the common case of several sibling rows.
  TgExpandable.list({
    super.key,
    required this.expanded,
    required List<Widget> children,
    this.duration = const Duration(milliseconds: 220),
    this.curve = Curves.easeOutCubic,
    this.reverseCurve = Curves.easeInCubic,
  }) : child = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        );

  final bool expanded;
  final Widget child;
  final Duration duration;
  final Curve curve;
  final Curve reverseCurve;

  @override
  State<TgExpandable> createState() => _TgExpandableState();
}

class _TgExpandableState extends State<TgExpandable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _progress;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      // Keep the reveal transition even when the platform reports reduced
      // motion (e.g. Android's animator duration scale is off); otherwise the
      // panel snaps open/closed with no visual feedback.
      animationBehavior: AnimationBehavior.preserve,
      value: widget.expanded ? 1 : 0,
    );
    _progress = CurvedAnimation(
      parent: _controller,
      curve: widget.curve,
      reverseCurve: widget.reverseCurve,
    );
    _controller.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant TgExpandable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration) {
      _controller.duration = widget.duration;
    }
    if (widget.expanded != oldWidget.expanded) {
      if (widget.expanded) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.expanded && _controller.isDismissed) {
      return const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: _progress,
      child: widget.child,
      builder: (context, child) {
        final t = _progress.value.clamp(0.0, 1.0);
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t,
            child: Opacity(
              opacity: t,
              child: IgnorePointer(
                ignoring: t < 1,
                child: ExcludeSemantics(
                  excluding: t == 0,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../l10n/x.dart';
import 'ai/pool_tab.dart';
import 'ai/providers_tab.dart';
import 'ai_model_picker.dart';
import 'tg_cells.dart';

/// Flattened 2-tab AI Gateway settings:
/// Tab 0: Weighted Sticky Model Pool + Retries + Defaults + Diagnostics
/// Tab 1: Modern Gateway Providers + Multi-Key Pools + Models
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  late int _tab = widget.initialTab.clamp(0, 1);

  @override
  Widget build(BuildContext context) {
    final cfg = AiScope.of(context);
    final p = context.p;
    final l = context.l;
    return SwipeBack(
      child: ColoredBox(
        color: p.gray,
        child: Column(children: [
          TgActionBar(
            title: l.aiTitle,
            raised: true,
            bottom: TgTabStrip(
              labels: [
                l.aiTabPool,
                l.aiTabProviders,
              ],
              index: _tab,
              onChange: (i) => setState(() => _tab = i),
            ),
          ),
          Expanded(
            child: Switcher(
              index: _tab,
              children: [
                AiPoolTab(cfg: cfg),
                AiProvidersTab(cfg: cfg),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

class Switcher extends StatefulWidget {
  const Switcher({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<Switcher> createState() => _SwitcherState();
}

class _SwitcherState extends State<Switcher>
    with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 240);
  static const _shift = 0.14;

  late final AnimationController _c =
      AnimationController(vsync: this, duration: _duration)..value = 1;
  int _current = 0;
  int _previous = -1;

  @override
  void initState() {
    super.initState();
    _current = widget.index;
  }

  @override
  void didUpdateWidget(Switcher old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    setState(() {
      _previous = _current;
      _current = widget.index;
    });
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = TgCurves.easeOutQuint.transform(_c.value);
        final dir = _current >= _previous ? 1.0 : -1.0;
        return Stack(fit: StackFit.expand, children: [
          for (var i = 0; i < widget.children.length; i++)
            Offstage(
              offstage: i != _current && (_c.isCompleted || i != _previous),
              child: Opacity(
                opacity: i == _current ? t : (1 - t),
                child: FractionalTranslation(
                  translation: Offset(
                    i == _current ? (1 - t) * _shift * dir : -t * _shift * dir,
                    0,
                  ),
                  child: widget.children[i],
                ),
              ),
            ),
        ]);
      },
    );
  }
}

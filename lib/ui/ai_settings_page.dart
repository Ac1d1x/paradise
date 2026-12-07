import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../data/ai/provider_model.dart';
import '../data/ai_config.dart';
import '../l10n/x.dart';
import 'ai/advanced_tab.dart';
import 'ai/chain_tab.dart';
import 'ai/providers_tab.dart';
import 'ai_model_picker.dart';
import 'tg_cells.dart';

/// Root AI screen in the layout of a current Telegram Android settings page:
/// a flat action bar with a ScrollSlidingTextTabStrip underneath, white
/// blocks with HeaderCells inside, TextCells with 24dp glyphs and grey
/// TextInfoPrivacyCells between the blocks. No cards, no chevrons.
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  int _tab = 0;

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
            bottom: TgTabStrip(labels: [l.aiTabProviders, l.aiTabChain, l.aiTabAdvanced], index: _tab, onChange: (i) => setState(() => _tab = i)),
          ),
          Expanded(
            child: Switcher(
              index: _tab,
              children: [
                AiProvidersTab(cfg: cfg),
                AiChainTab(cfg: cfg, active: _tab == 1),
                const AiAdvancedTab(),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

/// Slides and fades between tabs the way the strip indicator moves. Every tab
/// stays mounted so switching back neither refetches nor loses the scroll. A
/// switch made mid-flight picks the moving panes up where they are, so tapping
/// back and forth rewinds instead of snapping.
class Switcher extends StatefulWidget {
  const Switcher({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<Switcher> createState() => _SwitcherState();
}

class _SwitcherState extends State<Switcher> with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 280);
  static const _shift = 0.18;

  late final AnimationController _c = AnimationController(vsync: this, duration: _duration)..value = 1;
  int _current = 0;
  int _outgoing = -1;
  // panes still on their way out, each remembered at the pose it was caught
  // at, so a switch made mid-flight carries on instead of snapping to the ends
  List<({int i, double dx, double op})> _leaving = const [];
  // where the incoming pane starts: the strip side, or its own pose when it
  // was caught heading out
  (double, double) _inFrom = (_shift, 0);

  @override
  void initState() {
    super.initState();
    _current = widget.index;
    // once a flight settles, drop the leaving records so those panes go back
    // to being plainly offstage
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed && _leaving.isNotEmpty) setState(() => _leaving = const []);
    });
  }

  @override
  void didUpdateWidget(Switcher old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    final turning = !_c.isCompleted;
    final e = TgCurves.easeOutQuint.transform(_c.value);
    final dir = _outgoing < 0 || _current > _outgoing ? 1.0 : -1.0; // the flight in progress
    final ndir = widget.index > _current ? 1.0 : -1.0; // the flight we start now
    setState(() {
      var inFrom = (ndir * _shift, 0.0);
      final leaving = <({int i, double dx, double op})>[
        // the pane being left keeps going from exactly where it is
        (i: _current, dx: turning ? (1 - e) * dir * _shift : 0.0, op: turning ? e : 1.0),
      ];
      if (turning) {
        for (final r in _leaving) {
          if (r.i == widget.index) {
            inFrom = (r.dx + e * (-dir * _shift - r.dx), r.op * (1 - e)); // caught heading out, comes back
          } else {
            leaving.add((i: r.i, dx: r.dx + e * (-dir * _shift - r.dx), op: r.op * (1 - e)));
          }
        }
      }
      _leaving = leaving;
      _inFrom = inFrom;
      _outgoing = _current;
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
    final dir = _outgoing < 0 || _current > _outgoing ? 1.0 : -1.0;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final turning = !_c.isCompleted;
        final t = TgCurves.easeOutQuint.transform(_c.value);
        final exit = -dir * _shift; // the side a leaving pane departs to
        return Stack(fit: StackFit.expand, children: [
          // every pane always sits in the same wrapper chain, only parameters
          // change, so switching roles never remounts it and tabs keep their
          // scroll and state; the current pane is last so ghosts draw under it
          for (var i = 0; i < widget.children.length; i++)
            if (i != _current) _pane(i, turning, t, exit),
          _pane(_current, turning, t, exit),
        ]);
      },
    );
  }

  Widget _pane(int i, bool turning, double t, double exit) {
    final (dx, op) = _pose(i, turning, t, exit);
    final leaving = turning && _leaving.any((r) => r.i == i);
    final visible = i == _current || leaving;
    return Offstage(
      // keyed so a pane keeps its element (and state) even when its slot in
      // the stack changes as the current pane moves to the end
      key: ValueKey(i),
      offstage: !visible,
      child: IgnorePointer(
        ignoring: leaving,
        child: FractionalTranslation(
          translation: Offset(dx, 0),
          child: Opacity(opacity: op.clamp(0.0, 1.0), child: widget.children[i]),
        ),
      ),
    );
  }

  (double, double) _pose(int i, bool turning, double t, double exit) {
    if (!turning) return (0, 1);
    if (i == _current) return (_inFrom.$1 * (1 - t), _inFrom.$2 + (1 - _inFrom.$2) * t);
    for (final r in _leaving) {
      if (r.i == i) return (r.dx + (exit - r.dx) * t, r.op * (1 - t));
    }
    return (0, 1);
  }
}

/// exposed so the entry row in the settings tab can show a live summary
String aiProviderSummary(AiConfig cfg, AppLocalizations l) {
  final node = activeChain(cfg.settings).firstOrNull;
  if (node == null) return l.aiChainEmpty;
  final provider = findProvider(cfg.settings, node.providerId);
  return '${provider?.name ?? node.providerId} - ${modelDisplayLabel(cfg.settings, node.providerId, node.modelId, () => l.relayAutoModel)}';
}

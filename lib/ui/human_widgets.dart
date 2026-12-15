import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/human/hub.dart';
import '../data/store.dart';
import 'tg_cells.dart';

void hOpen(BuildContext context, Widget page) =>
    Navigator.of(context).push(TgRoute(builder: (_) => page));

TextStyle hStyle(Pal palette,
        {double size = 16,
        Color? color,
        FontWeight weight = FontWeight.w400}) =>
    TextStyle(
        color: color ?? palette.title,
        fontSize: size,
        fontWeight: weight,
        height: 1.25,
        decoration: TextDecoration.none);

/// Base tools controlled by `baseToolsEnabled`.
const kBaseTools = [
  'send_card',
  'ask',
];

/// Companion tools mounted when human mode + companion tools + proactive are on.
const kCompanionTools = [
  'remind',
];

/// Feature-mounted non-workspace tools (web, skills, generation).
const kExtendedTools = [
  'web_search',
  'web_fetch',
  'read_skill',
  'generate_image',
  'speak',
];

/// Workspace sandbox tools.
const kWorkspaceTools = {
  'exec_command',
  'write_stdin',
  'apply_patch',
  'view_image',
};

const kBuiltinTools = [
  ...kBaseTools,
  ...kExtendedTools,
  ...kCompanionTools,
  ...kWorkspaceTools,
];

class HLive extends StatelessWidget {
  const HLive({super.key, required this.builder});
  final Widget Function(BuildContext context, HumanHub hub, Pal palette)
      builder;

  @override
  Widget build(BuildContext context) {
    final hub = Store.of(context).human!;
    return ListenableBuilder(
        listenable: hub,
        builder: (context, _) => builder(context, hub, context.p));
  }
}

class HPage extends StatelessWidget {
  const HPage(
      {super.key,
      required this.title,
      required this.body,
      this.actions = const []});
  final String title;
  final List<Widget> Function(BuildContext context, HumanHub hub, Pal palette)
      body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return TgSettingsPage(
      title: title,
      actions: actions,
      builder: (context, _) => HLive(
        builder: (context, hub, palette) => ListView(
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 40),
          children: body(context, hub, palette),
        ),
      ),
    );
  }
}

Widget hSlider(Pal palette, String title, double value, double min, double max,
    ValueChanged<double> onChanged,
    {String Function(double value)? fmt}) {
  final span = max - min;
  final step =
      span > 1 ? 1.0 : (span >= 0.1 ? 0.01 : (span >= 0.01 ? 0.001 : span));
  return Container(
    color: palette.bg,
    padding: const EdgeInsets.fromLTRB(21, 10, 21, 4),
    child: Column(children: [
      Row(children: [
        Expanded(child: Text(title, style: hStyle(palette))),
        Text(fmt?.call(value) ?? value.toStringAsFixed(2),
            style: hStyle(palette,
                size: 15, color: palette.accent, weight: FontWeight.w500)),
      ]),
      SizedBox(
          height: 32,
          child: TgSlider(
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              step: step,
              onChanged: onChanged)),
    ]),
  );
}

String hClock(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

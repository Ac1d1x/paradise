import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/human/hub.dart';
import '../data/store.dart';
import '../l10n/x.dart';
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

/// The base module's tools, injected when `baseToolsEnabled` is on.
const kBaseTools = [
  'send_card',
  'ask',
  'get_time',
  'fetch_url',
];

/// Base tools plus the skills reader. Kept as the aggregate the older tools
/// summary and tests use; the settings page now exposes each peer module.
const kCoreTools = [
  ...kBaseTools,
  'read_skill',
];

/// Mounted only in companion mode, trimmed by their own switches.
const kCompanionTools = [
  'memory',
  'schedule',
  'chat_action',
];

/// The four tools the workspace pack adds to a bound conversation.
const kWorkspaceTools = {
  'exec_command',
  'write_stdin',
  'apply_patch',
  'view_image',
};

const kBuiltinTools = [...kCoreTools, ...kCompanionTools, ...kWorkspaceTools];

Iterable<String> visibleBuiltinTools(BuildContext context) {
  final on = Store.of(context).workspace.toolsEnabled;
  return [
    ...kCoreTools,
    ...kCompanionTools,
    if (on) ...kWorkspaceTools,
  ];
}

String toolsValue(BuildContext context, HumanHub hub) {
  final mcp = hub.mcp.tools.length;
  final total = visibleBuiltinTools(context).length + mcp;
  return mcp == 0 ? '$total' : '$total ($mcp MCP)';
}

/// The single line under the top-level "Tools and MCP" row: how many tools are
/// resident, whether the workspace pack is plugged in, and how many remote MCP
/// tools the progressive wrapper can reach.
String toolsSettingsSummary(BuildContext context, HumanHub hub) {
  final l = context.l;
  final ws = Store.of(context).workspace.toolsEnabled;
  return l.toolsSummary(
    kCoreTools.length + kCompanionTools.length,
    ws ? l.wsToolsOn : l.wsToolsOff,
    hub.mcp.tools.length,
  );
}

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

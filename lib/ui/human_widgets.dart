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

const kBuiltinTools = [
  'get_time',
  'schedule_message',
  'cancel_scheduled',
  'modify_scheduled',
  'list_scheduled',
  'set_status',
  'adjust_feeling',
  'write_memory',
  'read_memory',
  'complete_todo',
  'set_life_schedule',
  'pin_message',
  'edit_message',
  'quote_message',
  'update_world_entry',
  'adjust_rating',
  'send_sticker',
  'save_sticker',
  'recall_message',
  'send_typo',
  'send_image',
  'send_file',
  'send_svg',
  'send_html',
  'send_latex',
  'send_transfer',
  'ask',
  'read_file',
  'write_file',
  'edit_file',
  'list_dir',
  'glob',
  'grep',
  'shell',
  'view_image',
  'read_skill',
];

const kWorkspaceTools = {
  'read_file',
  'write_file',
  'edit_file',
  'list_dir',
  'glob',
  'grep',
  'shell',
  'view_image',
};

Iterable<String> visibleBuiltinTools(BuildContext context) {
  return Store.of(context).workspace.toolsEnabled
      ? kBuiltinTools
      : kBuiltinTools.where((tool) => !kWorkspaceTools.contains(tool));
}

String toolsValue(BuildContext context, HumanHub hub) {
  final mcp = hub.mcp.tools.length;
  final total = visibleBuiltinTools(context).length + mcp;
  return mcp == 0 ? '$total' : '$total ($mcp MCP)';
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

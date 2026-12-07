import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/ai/provider_model.dart' show ReplyMode;
import '../data/ai_config.dart';
import '../l10n/x.dart';
import 'ai_model_picker.dart';
import 'tg_cells.dart';

export 'tg_cells.dart' show TgGroup;

/// Shared row shape for the AI screens: icon tile, title, subtitle, optional
/// trailing value or switch, chevron when tappable.
class AiRow extends StatelessWidget {
  const AiRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.last = false,
    this.danger = false,
  });

  final Ic icon;
  final String title;
  final String? subtitle;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool last;
  final bool danger;

  @override
  Widget build(BuildContext context) => TgSettingsCell(
        icon: icon,
        colors: [context.p.aiIcon(ready: context.ai.ready)],
        title: title,
        sub: subtitle,
        subtitleLines: 2,
        value: value,
        trailing: trailing,
        onTap: onTap,
        last: last,
        danger: danger,
        showChevron: true,
      );
}

class TgFootnote extends StatelessWidget {
  const TgFootnote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Text(text, style: TextStyle(color: context.p.subtitle, fontSize: 13, height: 1.45, decoration: TextDecoration.none, fontWeight: FontWeight.w400)),
      );
}

class AiTag extends StatelessWidget {
  const AiTag(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(color: p.selector, borderRadius: BorderRadius.circular(4)),
      child: Text(label, style: TextStyle(color: p.subtitle, fontSize: 10, height: 1.3, decoration: TextDecoration.none, fontWeight: FontWeight.w500)),
    );
  }
}

Future<void> pickReplyMode(BuildContext context, AiConfig config) async {
  final l = context.l;
  final mode = await showAiSelect<ReplyMode>(
    context,
    title: l.aiReplyStyle,
    value: config.settings.replyMode,
    options: [
      (value: ReplyMode.full, label: l.aiReplyStyleFull, sub: l.aiReplyStyleFullSub),
      (value: ReplyMode.character, label: l.aiReplyStyleCharacter, sub: l.aiReplyStyleCharacterSub),
    ],
  );
  if (mode != null) config.update((settings) => settings.copyWith(replyMode: mode));
}

/// Single choice list presented as a sheet, used for every enum picker.
Future<T?> showAiSelect<T>(
  BuildContext context, {
  required String title,
  required T value,
  required List<({T value, String label, String? sub})> options,
}) =>
    showTgSheet<T>(
      context,
      (_) => _SelectSheet<T>(title: title, value: value, options: options),
    );

class _SelectSheet<T> extends StatelessWidget {
  const _SelectSheet({required this.title, required this.value, required this.options});

  final String title;
  final T value;
  final List<({T value, String label, String? sub})> options;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final mq = MediaQuery.of(context);
    return TgSheet(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: mq.size.height * 0.7),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
            child: Text(title, style: TextStyle(color: p.title, fontSize: 17, fontWeight: FontWeight.w600, decoration: TextDecoration.none)),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              children: [
                for (final o in options)
                  Tap(
                    scale: .99,
                    onTap: () => Navigator.of(context).pop(o.value),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
                      decoration: BoxDecoration(
                        color: o.value == value ? p.accent.withAlpha(30) : p.bg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: o.value == value ? p.accent : const Color(0x00000000), width: .6),
                      ),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(o.label, style: TextStyle(color: p.title, fontSize: 16, decoration: TextDecoration.none, fontWeight: FontWeight.w500)),
                            if (o.sub != null) Text(o.sub!, style: TextStyle(color: p.subtitle, fontSize: 13, height: 1.3, decoration: TextDecoration.none)),
                          ]),
                        ),
                        if (o.value == value) TgIcon(Ic.check, color: p.accent, size: 20, stroke: 2.2),
                      ]),
                    ),
                  ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

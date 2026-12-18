import 'package:flutter/widgets.dart';

import '../data/conversation/reply_tool.dart' show ToolPerm;
import '../l10n/x.dart';
import 'tg_cells.dart';

class ToolToggleCell extends StatelessWidget {
  const ToolToggleCell({
    super.key,
    required this.title,
    required this.toolName,
    required this.enabled,
    required this.askBeforeUse,
    required this.onEnabledChanged,
    required this.onAskChanged,
    this.moduleEnabled = true,
    this.detail,
  });

  final String title;
  final String toolName;
  final bool enabled;
  final bool askBeforeUse;
  final bool moduleEnabled;
  final String? detail;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<bool> onAskChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final status = !moduleEnabled
        ? l.toolContextModuleOff
        : enabled
            ? l.toolContextEnabled
            : l.toolContextDisabled;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TgCheckCell(
          title: title,
          subtitle: [toolName, if (detail != null) detail!, status].join(' · '),
          value: enabled,
          onChanged: onEnabledChanged,
          divider: enabled,
        ),
        TgExpandable(
          expanded: enabled,
          child: TgCheckCell(
            title: l.toolAskBeforeUse,
            value: askBeforeUse,
            divider: false,
            onChanged: onAskChanged,
          ),
        ),
      ],
    );
  }
}

bool toolEnabled(ToolPerm permission) => permission != ToolPerm.deny;
bool toolAskBeforeUse(ToolPerm permission) => permission == ToolPerm.ask;

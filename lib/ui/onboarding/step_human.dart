import 'package:flutter/widgets.dart';

import '../../core/ui_kit.dart';
import '../../l10n/x.dart';
import '../human_widgets.dart' show HLive;
import '../tg_cells.dart';
import 'common.dart';

/// Onboarding keeps the two switches that define the experience; the detailed
/// feel presets live in Settings > Humanize.
OnboardingStep buildHumanStep() => OnboardingStep(
      title: (l) => l.onboardHumanTitle,
      body: (l) => l.onboardHumanBody,
      build: (c, flow) => const _HumanBody(),
    );

class _HumanBody extends StatelessWidget {
  const _HumanBody();

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HLive(
      builder: (c, h, p) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
          children: [
            TgSection(
              footer: l.humanFooter,
              children: [
                TgCheckCell(
                  title: l.onboardHumanEnabled,
                  subtitle: l.humanSubtitle,
                  icon: Ic.smile,
                  value: h.settings.enabled,
                  onChanged: (v) {
                    h.settings.enabled = v;
                    h.changed();
                  },
                ),
                TgCheckCell(
                  title: l.humanToolsEnabled,
                  subtitle: l.humanToolsEnabledSub,
                  icon: Ic.gear,
                  value: h.settings.toolsEnabled,
                  divider: false,
                  onChanged: (v) {
                    h.settings.toolsEnabled = v;
                    h.changed();
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

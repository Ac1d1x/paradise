import 'package:flutter/widgets.dart';

import '../../core/anim.dart';
import '../../core/ui_kit.dart';
import '../../core/theme.dart';
import '../../data/human/human_models.dart';
import '../../l10n/x.dart';
import '../human_widgets.dart' show HLive;
import '../tg_cells.dart';
import 'common.dart';

/// Each companion subsystem has an independent switch.
OnboardingStep buildHumanStep() => OnboardingStep(
      title: (l) => l.onboardHumanTitle,
      body: (l) => l.onboardHumanBody,
      build: (c, flow) => const _HumanBody(),
    );

class _HumanBody extends StatelessWidget {
  const _HumanBody();

  static const _presets = [
    HumanPreset.natural,
    HumanPreset.crisp,
    HumanPreset.gentle,
  ];

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HLive(
      builder: (c, h, p) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
          children: [
            TgSection(
              children: [
                TgCheckCell(
                  title: l.humanPromptEnabled,
                  subtitle: l.humanPromptEnabledSub,
                  icon: Ic.smile,
                  value: h.settings.promptEnabled,
                  onChanged: (v) {
                    h.settings.promptEnabled = v;
                    h.changed(settings: true);
                  },
                ),
                TgCheckCell(
                  title: l.humanSplitEnabled,
                  subtitle: l.humanSplitEnabledSub,
                  icon: Ic.chats,
                  value: h.settings.splitEngineEnabled,
                  onChanged: (v) {
                    h.settings.splitEngineEnabled = v;
                    h.changed(settings: true);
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
                    h.changed(settings: true);
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (final preset in _presets)
              _PresetCard(
                title: _title(l, preset),
                subtitle: _sub(l, preset),
                live: presetOf(h.settings) == preset,
                onTap: () {
                  applyPreset(h.settings, preset);
                  h.changed(settings: true);
                },
              ),
          ],
        );
      },
    );
  }

  static String _title(AppLocalizations l, HumanPreset preset) =>
      switch (preset) {
        HumanPreset.crisp => l.humanPresetCrisp,
        HumanPreset.gentle => l.humanPresetGentle,
        _ => l.humanPresetNatural,
      };

  static String _sub(AppLocalizations l, HumanPreset preset) =>
      switch (preset) {
        HumanPreset.crisp => l.humanPresetCrispSub,
        HumanPreset.gentle => l.humanPresetGentleSub,
        _ => l.humanPresetNaturalSub,
      };
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.title,
    required this.subtitle,
    required this.live,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool live;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Tap(
      scale: .98,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: live ? p.accent.withAlpha(22) : p.gray,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: live ? p.accent : const Color(0x00000000), width: 1.2),
        ),
        child: Row(children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                    color: live ? p.accent : p.subtitle, width: 1.6)),
            child: live
                ? Center(
                    child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                            shape: BoxShape.circle, color: p.accent)))
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: TextStyle(
                      color: live ? p.accent : p.title,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style: TextStyle(
                      color: p.subtitle,
                      fontSize: 12.5,
                      decoration: TextDecoration.none,
                      height: 1.3)),
            ]),
          ),
        ]),
      ),
    );
  }
}

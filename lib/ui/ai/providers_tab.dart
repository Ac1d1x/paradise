import 'package:flutter/widgets.dart';

import '../../core/provider_icons.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/provider_model.dart';
import '../../data/ai_config.dart';
import '../../l10n/x.dart';
import '../provider_detail_page.dart';
import '../tg_cells.dart';
import 'provider_wizard.dart';

class AiProvidersTab extends StatelessWidget {
  const AiProvidersTab({super.key, required this.cfg});

  final AiConfig cfg;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final settings = cfg.settings;
    final active = activeChain(settings);
    final ready = cfg.ready;

    return ListView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
      physics: const ClampingScrollPhysics(),
      children: [
        Container(
          color: p.bg,
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(shape: BoxShape.circle, color: p.aiIcon(ready: ready)),
              child: const Center(child: TgIcon(Ic.ai, color: Color(0xFFFFFFFF), size: 40, stroke: 2)),
            ),
            const SizedBox(height: 14),
            Text(ready ? l.aiReadyTitle : l.aiNotReadyTitle,
                style: TextStyle(
                    color: p.title, fontSize: 20, fontWeight: FontWeight.w600, decoration: TextDecoration.none)),
            const SizedBox(height: 6),
            Text(
              ready ? cfg.chainSummary : l.aiNotReadyMessage,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: p.subtitle,
                  fontSize: 14,
                  height: 1.35,
                  decoration: TextDecoration.none,
                  fontWeight: FontWeight.w400),
            ),
            if (active.isNotEmpty) ...[
              const SizedBox(height: 12),
              TgChip(l.aiOnChainCount(active.length), accent: true),
            ],
          ]),
        ),
        const SizedBox(height: 12),
        TgSection(
          header: l.aiProvidersHeader,
          footer: l.aiProvidersFooter,
          children: [
            for (final provider in settings.providers) _ProviderCell(provider: provider, cfg: cfg),
            TgTextCell(
                icon: Ic.plus,
                title: l.aiAddProvider,
                color: p.accent,
                divider: false,
                onTap: () => openProviderWizard(context)),
          ],
        ),
      ],
    );
  }
}

class _ProviderCell extends StatelessWidget {
  const _ProviderCell({required this.provider, required this.cfg});

  final Provider provider;
  final AiConfig cfg;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final hasKey = cfg.hasUsableKey(provider.id);
    final inChain = activeChain(cfg.settings).where((node) => node.providerId == provider.id).length;
    final parts = <String>[
      if (!provider.enabled) l.aiHealthDisabled,
      hasKey ? l.aiKeySet : l.aiNoKey,
      if (inChain > 0) l.aiProviderOnChain(inChain),
      if (provider.models.isNotEmpty) l.aiProviderModels(provider.models.length),
    ];
    return TgTextCell(
      leading: ProviderAvatar(
          name: provider.name, baseUrl: provider.baseUrl, color: p.aiIcon(ready: cfg.ready), size: 42, radius: 21),
      title: provider.name,
      subtitle: parts.join(' · '),
      subtitleColor: hasKey && provider.enabled ? p.accent : p.subtitle,
      onTap: () => openProviderDetail(context, provider.id),
    );
  }
}

import 'package:flutter/widgets.dart';

import '../../core/anim.dart';
import '../../core/overlays.dart';
import '../../core/provider_icons.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/schema.dart';
import '../../data/ai_config.dart';
import '../../l10n/x.dart';
import '../tg_cells.dart';
import 'provider_editor_page.dart';

/// Tab 2: modern gateway providers list plus the built-in free relay banner.
class AiProvidersTab extends StatefulWidget {
  const AiProvidersTab({super.key, required this.cfg});

  final AiConfig cfg;

  @override
  State<AiProvidersTab> createState() => _AiProvidersTabState();
}

class _AiProvidersTabState extends State<AiProvidersTab> {
  bool _enablingRelay = false;

  Future<void> _enableRelay() async {
    if (_enablingRelay) return;
    setState(() => _enablingRelay = true);
    final warning = await widget.cfg.enableRelay();
    if (!mounted) return;
    setState(() => _enablingRelay = false);
    if (warning.isNotEmpty) {
      showBulletin(context, warning);
    } else {
      showBulletin(context, context.l.aiRelayEnabledBulletin);
    }
  }

  Future<void> _addFromTemplate(BuildContext context) async {
    final picked = await showTgSheet<ProviderTemplate>(
      context,
      (_) => const _TemplateSheet(),
    );
    if (picked == null || !context.mounted) return;
    final id = widget.cfg.newId(picked.key);
    final created = picked.instantiate(id);
    widget.cfg.addProvider(created);
    await openProviderEditor(context, created.id);
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.cfg;
    final p = context.p;
    final l = context.l;
    final relayOn = cfg.relayEnabled;
    final providers = cfg.settings.providers;

    return ListView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 28),
      physics: const ClampingScrollPhysics(),
      children: [
        const SizedBox(height: 12),
        TgExpandable(
          expanded: !relayOn,
          child: TgSection(
            header: l.onboardModelRelayTitle,
            footer: l.onboardModelRelayNotice,
            children: [
              TgTextCell(
                icon: Ic.ai,
                iconColor: p.accent,
                title: _enablingRelay ? '...' : l.onboardModelRelayEnable,
                subtitle: l.onboardModelRelayBody,
                divider: false,
                onTap: _enablingRelay ? null : _enableRelay,
              ),
            ],
          ),
        ),
        TgSection(
          header: l.aiProvidersConfigured,
          children: [
            for (final prov in providers) _providerRow(context, prov),
            TgTextCell(
              icon: Ic.plus,
              iconColor: p.accent,
              title: l.aiAddProvider,
              subtitle: l.aiAddProviderSub,
              divider: false,
              onTap: () => _addFromTemplate(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _providerRow(BuildContext context, Provider prov) {
    final p = context.p;
    final l = context.l;
    final cfg = widget.cfg;
    final keyCount = cfg.usableKeys(prov.id).length;
    final totalKeys = cfg.keysOf(prov.id).length;
    final modelCount = prov.models.length;
    final proto = protocolShortLabel(prov.protocol);
    final keyText = totalKeys == 0
        ? l.aiProviderNoKey
        : (keyCount == totalKeys
            ? '$keyCount Key'
            : '$keyCount/$totalKeys Key');
    final sub = '$proto${l.listSep}$keyText${l.listSep}${l.aiProviderModelCount(modelCount)}';

    return Tap(
      scale: .995,
      onTap: () => openProviderEditor(context, prov.id),
      child: Container(
        color: p.bg,
        padding: const EdgeInsets.fromLTRB(16, 11, 21, 11),
        child: Row(children: [
          ProviderAvatar(
            name: prov.name,
            baseUrl: prov.baseUrl,
            color: p.accent,
            size: 34,
          ),
          const SizedBox(width: 22),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(
                    child: Text(
                      prov.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: prov.enabled ? p.title : p.subtitle,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  if (prov.relay) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: p.accent.withAlpha(24),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        l.aiProviderFreeBadge,
                        style: TextStyle(
                          color: p.accent,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ]),
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.subtitle,
                    fontSize: 12.5,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TgSwitch(
            value: prov.enabled,
            onChanged: (v) =>
                cfg.patchProvider(prov.id, (cur) => cur.copyWith(enabled: v)),
          ),
        ]),
      ),
    );
  }
}

class _TemplateSheet extends StatelessWidget {
  const _TemplateSheet();

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    return TgSheet(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Text(
                l.aiProviderTemplateTitle,
                style: TextStyle(
                  color: p.title,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: [
                  for (final tpl in providerTemplates)
                    Tap(
                      scale: .99,
                      onTap: () => Navigator.of(context).pop(tpl),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: p.bg,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: p.divider, width: .5),
                        ),
                        child: Row(children: [
                          ProviderAvatar(
                            name: tpl.name,
                            baseUrl: tpl.baseUrl,
                            color: p.accent,
                            size: 30,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tpl.name,
                                  style: TextStyle(
                                    color: p.title,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  tpl.subtitle,
                                  style: TextStyle(
                                    color: p.subtitle,
                                    fontSize: 12.5,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ]),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

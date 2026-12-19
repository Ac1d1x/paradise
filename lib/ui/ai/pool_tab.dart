import 'package:flutter/widgets.dart';

import '../../app_info.dart';
import '../../core/anim.dart';
import '../../core/overlays.dart';
import '../../core/provider_icons.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/schema.dart';
import '../../data/ai_config.dart';
import '../../l10n/x.dart';
import '../ai_model_picker.dart';
import '../ai_widgets.dart';
import '../tg_cells.dart';
import 'ai_diagnostics_page.dart';

/// Tab 1: sticky weighted model pool, HTTP retry, defaults and network.
class AiPoolTab extends StatefulWidget {
  const AiPoolTab({super.key, required this.cfg});

  final AiConfig cfg;

  @override
  State<AiPoolTab> createState() => _AiPoolTabState();
}

class _AiPoolTabState extends State<AiPoolTab> {
  var _advancedNetwork = false;

  AiConfig get cfg => widget.cfg;

  @override
  Widget build(BuildContext context) {
    final cfg = widget.cfg;
    final s = cfg.settings;
    final l = context.l;
    final p = context.p;
    final active = activePool(s);
    final totalWeight = active.fold<int>(0, (sum, e) => sum + e.weight);

    return ListView(
      padding:
          EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 28),
      physics: const ClampingScrollPhysics(),
      children: [
        const SizedBox(height: 12),
        TgSection(
          header: l.aiPoolSectionHeader,
          footer: l.aiPoolSectionFooter,
          children: [
            TgCheckCell(
              icon: Ic.ai,
              title: l.aiStickyTitle,
              subtitle: l.aiStickySub,
              value: s.stickyRouting,
              onChanged: (v) => cfg.update((x) => x.copyWith(stickyRouting: v)),
            ),
            if (s.pool.isEmpty)
              TgTextCell(
                icon: Ic.info,
                title: l.aiPoolEmptyTitle,
                subtitle: l.aiPoolEmptySub,
              )
            else
              for (final entry in s.pool)
                _poolRow(context, entry, totalWeight: totalWeight),
            TgTextCell(
              icon: Ic.plus,
              iconColor: p.accent,
              title: l.aiPoolAdd,
              divider: s.stickyRouting,
              onTap: () => _addToPool(context),
            ),
            TgExpandable(
              expanded: s.stickyRouting,
              child: TgTextCell(
                icon: Ic.regen,
                title: l.aiStickyReset,
                divider: false,
                onTap: () {
                  cfg.gateway.clearSticky();
                  showBulletin(context, l.aiStickyResetDone);
                },
              ),
            ),
          ],
        ),
        TgSection(
          header: l.aiSamplingHeader,
          footer: l.aiSamplingFooter,
          children: [
            TgTextCell(
              icon: Ic.textSize,
              title: l.aiTemperature,
              value: s.defaultTemperature.toStringAsFixed(2),
              onTap: () => _pickTemperature(context),
            ),
            TgTextCell(
              icon: Ic.list,
              title: l.aiMaxOutput,
              value: s.defaultMaxOutput > 0
                  ? l.pluralTokens(s.defaultMaxOutput)
                  : l.aiModelDefault,
              divider: false,
              onTap: () => _pickMaxOutput(context),
            ),
          ],
        ),
        TgSection(children: [
          TgTextCell(
            icon: Ic.gear,
            title: l.aiNetworkAdvanced,
            subtitle: l.aiNetworkAdvancedSub,
            value: _advancedNetwork ? l.profileOn : null,
            divider: _advancedNetwork,
            onTap: () => setState(() => _advancedNetwork = !_advancedNetwork),
          ),
          TgExpandable(
            expanded: _advancedNetwork,
            child: Column(children: [
              TgSection(
                header: l.aiRetryHeader,
                footer: l.aiRetryFooter,
                children: [
                  TgTextCell(
                    icon: Ic.regen,
                    title: l.aiRetryRounds,
                    value: s.retry.maxRetries == 0
                        ? l.aiRetryOff
                        : l.aiRetryRoundsCount(s.retry.maxRetries),
                    onTap: () => _pickRetryRounds(context),
                  ),
                  TgTextCell(
                    icon: Ic.clock,
                    title: l.aiRetryInterval,
                    value: _fmtMs(s.retry.retryIntervalMs),
                    onTap: () => _pickRetryInterval(context),
                  ),
                  TgCheckCell(
                    icon: Ic.clock,
                    title: l.aiRetryRespectHeader,
                    value: s.retry.respectRetryAfter,
                    divider: false,
                    onChanged: (v) => cfg.update(
                      (x) => x.copyWith(
                        retry: x.retry.copyWith(respectRetryAfter: v),
                      ),
                    ),
                  ),
                ],
              ),
              TgSection(
                header: l.aiNetworkHeader,
                children: [
                  TgTextCell(
                    icon: Ic.clock,
                    title: l.aiNetTimeouts,
                    subtitle:
                        '${_fmtMs(s.timeout.connectMs)} / ${_fmtMs(s.timeout.firstEventMs)} / ${_fmtMs(s.timeout.idleMs)}',
                    onTap: () => _editTimeouts(context),
                  ),
                  TgTextCell(
                    icon: Ic.user,
                    title: l.aiUserAgent,
                    subtitle: s.userAgent.trim().isEmpty
                        ? defaultUserAgent
                        : s.userAgent,
                    onTap: () => _pickUserAgent(context),
                  ),
                  TgTextCell(
                    icon: Ic.list,
                    title: l.aiGlobalHeaders,
                    subtitle: s.globalHeaders.isEmpty
                        ? l.aiHeadersNone
                        : s.globalHeaders.keys.join(', '),
                    onTap: () => _pickGlobalHeaders(context),
                  ),
                  TgCheckCell(
                    title: l.aiDiagRecord,
                    value: s.requestLogEnabled,
                    onChanged: (v) =>
                        cfg.update((x) => x.copyWith(requestLogEnabled: v)),
                  ),
                  TgTextCell(
                    icon: Ic.list,
                    title: l.aiDiagTitle,
                    value: '${cfg.requestLog.entries.length}',
                    divider: false,
                    onTap: () => openAiDiagnostics(context, cfg.requestLog),
                  ),
                ],
              ),
            ]),
          ),
        ]),
      ],
    );
  }

  Widget _poolRow(
    BuildContext context,
    PoolEntry entry, {
    required int totalWeight,
  }) {
    final p = context.p;
    final l = context.l;
    final s = cfg.settings;
    final provider = findProvider(s, entry.providerId);
    final model = findModel(s, entry.providerId, entry.modelId);
    final usable = provider != null &&
        provider.enabled &&
        entry.enabled &&
        cfg.hasUsableKey(provider.id);
    final pct = (usable && totalWeight > 0)
        ? (entry.weight * 100 / totalWeight).round()
        : 0;
    final proto = provider == null
        ? ''
        : protocolShortLabel(resolveProtocol(provider, model));
    final title = modelDisplayLabel(
      s,
      entry.providerId,
      entry.modelId,
      () => autoModelLabel(l),
    );
    final statusNote = provider == null
        ? l.aiPoolMissingProvider
        : !provider.enabled
            ? l.aiPoolProviderOff
            : !cfg.hasUsableKey(provider.id)
                ? l.aiPoolNoKey
                : '$proto${l.listSep}${l.aiPoolWeightShort(entry.weight, pct)}';

    return Tap(
      scale: .995,
      onTap: () => _openEntrySheet(context, entry),
      child: Container(
        color: p.bg,
        padding: const EdgeInsets.fromLTRB(17, 11, 21, 11),
        child: Row(children: [
          if (provider != null)
            ProviderAvatar(
              name: provider.name,
              baseUrl: provider.baseUrl,
              color: p.accent,
              size: 32,
            )
          else
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.gray,
                borderRadius: BorderRadius.circular(8),
              ),
              child: TgIcon(Ic.ai, color: p.accent, size: 18),
            ),
          const SizedBox(width: 23),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: entry.enabled ? p.title : p.subtitle,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${provider?.name ?? entry.providerId}${l.listSep}$statusNote',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: usable ? p.subtitle : p.danger,
                    fontSize: 12.5,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TgSwitch(
            value: entry.enabled,
            onChanged: (v) => cfg.patchPoolEntry(entry.id, enabled: v),
          ),
        ]),
      ),
    );
  }

  Future<void> _addToPool(BuildContext context) async {
    final l = context.l;
    final picked = await showAiModelPicker(
      context,
      cfg: cfg,
      title: l.aiPoolPickTitle,
    );
    if (picked == null || picked.providerId.isEmpty) return;
    final added = cfg.addPoolEntry(picked.providerId, picked.modelId);
    if (added == null && context.mounted) {
      showBulletin(context, l.aiPoolAlreadyIn);
    }
  }

  Future<void> _openEntrySheet(BuildContext context, PoolEntry entry) async {
    await showTgSheet<void>(
      context,
      (_) => _PoolEntrySheet(cfg: cfg, entryId: entry.id),
    );
  }

  Future<void> _pickRetryRounds(BuildContext context) async {
    final l = context.l;
    final v = await showAiSelect<int>(
      context,
      title: l.aiRetryRoundsTitle,
      value: cfg.settings.retry.maxRetries,
      options: [
        for (final n in const [0, 1, 2, 3, 5, 8])
          (
            value: n,
            label: n == 0 ? l.aiRetryOffZero : l.aiRetryRoundsCount(n),
            sub: null,
          ),
      ],
    );
    if (v != null) {
      cfg.update((s) => s.copyWith(retry: s.retry.copyWith(maxRetries: v)));
    }
  }

  Future<void> _pickRetryInterval(BuildContext context) async {
    final v = await showAiSelect<int>(
      context,
      title: context.l.aiRetryInterval,
      value: cfg.settings.retry.retryIntervalMs,
      options: [
        for (final ms in const [500, 1000, 1500, 2000, 3000, 5000, 10000])
          (value: ms, label: _fmtMs(ms), sub: null),
      ],
    );
    if (v != null) {
      cfg.update(
        (s) => s.copyWith(retry: s.retry.copyWith(retryIntervalMs: v)),
      );
    }
  }

  Future<void> _pickTemperature(BuildContext context) async {
    final l = context.l;
    final v = await showAiSelect<double>(
      context,
      title: l.aiTemperature,
      value: cfg.settings.defaultTemperature,
      options: [
        for (final t in const [0.0, 0.2, 0.4, 0.7, 1.0, 1.3])
          (
            value: t,
            label: t.toStringAsFixed(2),
            sub: t == 0
                ? l.aiTempDeterministic
                : (t <= 0.4
                    ? l.aiTempFocused
                    : (t <= 1.0 ? l.aiTempBalanced : l.aiTempLoose)),
          ),
      ],
    );
    if (v != null) cfg.update((s) => s.copyWith(defaultTemperature: v));
  }

  Future<void> _pickMaxOutput(BuildContext context) async {
    final l = context.l;
    final v = await showAiSelect<int>(
      context,
      title: l.aiMaxOutput,
      value: cfg.settings.defaultMaxOutput,
      options: [
        for (final o in const [0, 1024, 2048, 4096, 8192, 16384, 32768])
          (
            value: o,
            label: o == 0 ? l.aiModelDefault : l.pluralTokens(o),
            sub: o == 0 ? l.aiUseCatalogDefault : null,
          ),
      ],
    );
    if (v != null) cfg.update((s) => s.copyWith(defaultMaxOutput: v));
  }

  Future<void> _editTimeouts(BuildContext context) async {
    final l = context.l;
    final t = cfg.settings.timeout;
    final raw = await showTgInput(
      context,
      title: l.aiNetTimeouts,
      initial:
          '${t.connectMs ~/ 1000}, ${t.firstEventMs ~/ 1000}, ${t.idleMs ~/ 1000}, ${t.totalMs ~/ 1000}',
      hint: l.aiNetTimeoutsHint,
    );
    if (raw == null) return;
    final nums = raw
        .split(RegExp(r'[,，\s]+'))
        .map((e) => int.tryParse(e.trim()))
        .whereType<int>()
        .toList();
    if (nums.isEmpty) return;
    final updated = TimeoutPolicy.fromJson({
      'connectMs': nums[0] * 1000,
      if (nums.length > 1) 'firstEventMs': nums[1] * 1000,
      if (nums.length > 2) 'idleMs': nums[2] * 1000,
      if (nums.length > 3) 'totalMs': nums[3] * 1000,
    });
    cfg.update((s) => s.copyWith(timeout: updated));
  }

  Future<void> _pickUserAgent(BuildContext context) async {
    final l = context.l;
    final v = await showTgInput(
      context,
      title: l.aiUserAgent,
      initial: cfg.settings.userAgent,
      hint: l.aiUserAgentHint,
    );
    if (v != null) cfg.update((s) => s.copyWith(userAgent: v.trim()));
  }

  Future<void> _pickGlobalHeaders(BuildContext context) async {
    final l = context.l;
    final initial = cfg.settings.globalHeaders.entries
        .map((e) => '${e.key}: ${e.value}')
        .join('\n');
    final v = await showTgInput(
      context,
      title: l.aiGlobalHeaders,
      initial: initial,
      hint: l.aiHeadersHint,
      maxLines: 5,
    );
    if (v == null) return;
    final map = <String, String>{};
    for (final line in v.split('\n')) {
      final sep = line.indexOf(':');
      if (sep <= 0) continue;
      final k = line.substring(0, sep).trim();
      if (k.isNotEmpty) map[k] = line.substring(sep + 1).trim();
    }
    cfg.update((s) => s.copyWith(globalHeaders: map));
  }
}

class _PoolEntrySheet extends StatelessWidget {
  const _PoolEntrySheet({
    required this.cfg,
    required this.entryId,
  });

  final AiConfig cfg;
  final String entryId;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    return ListenableBuilder(
      listenable: cfg,
      builder: (context, _) {
        final entry =
            cfg.settings.pool.where((e) => e.id == entryId).firstOrNull;
        if (entry == null) return const SizedBox.shrink();
        final params = entry.params;
        return TgSheet(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Text(
                    entry.modelId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.title,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                TgTextCell(
                  icon: Ic.up,
                  title: l.aiPoolWeightTitle,
                  value: '${entry.weight}',
                  onTap: () async {
                    final raw = await showTgInput(
                      context,
                      title: l.aiPoolWeightInput,
                      initial: '${entry.weight}',
                      hint: '10',
                    );
                    final v = int.tryParse(raw?.trim() ?? '');
                    if (v != null && v > 0) {
                      cfg.patchPoolEntry(entry.id, weight: v);
                    }
                  },
                ),
                TgTextCell(
                  icon: Ic.textSize,
                  title: l.aiTemperature,
                  value:
                      params.temperature?.toStringAsFixed(2) ?? l.aiPoolInherit,
                  onTap: () async {
                    final picked = await showAiSelectOptional<double>(
                      context,
                      title: l.aiTemperature,
                      value: params.temperature,
                      options: [
                        (value: null, label: l.aiPoolInherit, sub: null),
                        for (final t in const [0.0, 0.3, 0.7, 1.0, 1.3])
                          (value: t, label: t.toStringAsFixed(2), sub: null),
                      ],
                    );
                    if (picked == null) return;
                    cfg.patchPoolEntry(
                      entry.id,
                      params: params.copyWith(temperature: picked.value),
                    );
                  },
                ),
                TgTextCell(
                  icon: Ic.list,
                  title: l.aiMaxOutput,
                  value: params.maxOutput != null
                      ? l.pluralTokens(params.maxOutput!)
                      : l.aiPoolInherit,
                  onTap: () async {
                    final picked = await showAiSelectOptional<int>(
                      context,
                      title: l.aiMaxOutput,
                      value: params.maxOutput,
                      options: [
                        (value: null, label: l.aiPoolInherit, sub: null),
                        for (final o in const [1024, 2048, 4096, 8192, 16384])
                          (value: o, label: l.pluralTokens(o), sub: null),
                      ],
                    );
                    if (picked == null) return;
                    cfg.patchPoolEntry(
                      entry.id,
                      params: params.copyWith(maxOutput: picked.value),
                    );
                  },
                ),
                TgTextCell(
                  icon: Ic.ai,
                  title: l.aiNodeReasoning,
                  value: params.reasoning.name,
                  onTap: () async {
                    final v = await showAiSelect<ReasoningEffort>(
                      context,
                      title: l.aiNodeReasoning,
                      value: params.reasoning,
                      options: [
                        for (final r in ReasoningEffort.values)
                          (value: r, label: r.name, sub: null),
                      ],
                    );
                    if (v != null) {
                      cfg.patchPoolEntry(
                        entry.id,
                        params: params.copyWith(reasoning: v),
                      );
                    }
                  },
                ),
                TgTextCell(
                  icon: Ic.trash,
                  iconColor: p.danger,
                  title: l.aiPoolRemove,
                  divider: false,
                  onTap: () {
                    cfg.removePoolEntry(entry.id);
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

String _fmtMs(int ms) {
  if (ms <= 0) return '0';
  if (ms % 1000 == 0) return '${ms ~/ 1000}s';
  return '${(ms / 1000).toStringAsFixed(1)}s';
}

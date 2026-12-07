import 'dart:async';

import 'package:flutter/material.dart' show Tooltip;
import 'package:flutter/widgets.dart';

import '../../core/anim.dart';
import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/errors.dart';
import '../../data/ai/health.dart';
import '../../data/ai/provider_model.dart';
import '../../data/ai/request_log.dart';
import '../../data/ai/tokenizer.dart';
import '../../data/ai_config.dart';
import '../../l10n/errors.dart';
import '../../l10n/x.dart';
import '../ai_model_picker.dart';
import '../ai_widgets.dart';
import '../compaction_page.dart';
import '../tg_cells.dart';
import 'node_params_sheet.dart';
import 'route_preview.dart';

class AiChainTab extends StatelessWidget {
  const AiChainTab({super.key, required this.cfg, required this.active});

  final AiConfig cfg;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final s = cfg.settings;
    final c = s.compaction;

    return ListView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
      physics: const ClampingScrollPhysics(),
      children: [
        const SizedBox(height: 12),
        _ChainOverview(cfg: cfg, active: active),
        TgSection(
          header: l.aiCompactionHeader,
          footer: l.aiCompactionFooter,
          children: [
            TgCheckCell(
              title: l.aiCompactionToggle,
              subtitle: l.aiCompactionToggleSub,
              value: c.enabled,
              onChanged: (enabled) => cfg.patchCompaction((current) => current.copyWith(enabled: enabled)),
            ),
            TgTextCell(
              title: l.aiSummaryModel,
              subtitle: c.providerId.isEmpty
                  ? l.aiSummaryModelFollows
                  : '${findProvider(s, c.providerId)?.name ?? c.providerId} · ${c.modelId}',
              onTap: () => _pickCompactionModel(context),
            ),
            TgTextCell(
              title: l.aiSummaryLength,
              value: l.pluralChars(c.targetChars),
              onTap: () => _pickTarget(context),
            ),
            TgTextCell(
              title: l.aiCompactTestRow,
              icon: Ic.list,
              divider: false,
              onTap: () => openCompactionTest(context),
            ),
          ],
        ),
        TgSection(
          header: l.aiHistoryImagesHeader,
          footer: l.aiHistoryImagesFooter,
          children: [
            TgTextCell(
              title: l.aiHistoryImages,
              value: s.historyImages == 0 ? l.aiHistoryImagesOff : l.pluralImages(s.historyImages),
              divider: false,
              onTap: () => _pickHistoryImages(context),
            ),
          ],
        ),
        TgSection(children: [
          TgTextCell(icon: Ic.regen, title: l.aiHealthReset, divider: false, onTap: () => cfg.gateway.health.reset()),
        ]),
      ],
    );
  }

  Future<void> _pickCompactionModel(BuildContext context) async {
    final picked =
        await showAiModelPicker(context, cfg: cfg, title: context.l.aiSummaryModelPickerTitle, allowFollowChain: true);
    if (picked == null || !context.mounted) return;
    cfg.patchCompaction((c) => c.copyWith(providerId: picked.providerId, modelId: picked.modelId));
  }

  Future<void> _pickTarget(BuildContext context) async {
    const options = [600, 1200, 2000, 3000, 4000, 6000];
    final cur = cfg.settings.compaction.targetChars;
    final l = context.l;
    final v = await showAiSelect<int>(
      context,
      title: l.aiSummaryLengthTitle,
      value: cur,
      options: [
        if (!options.contains(cur)) (value: cur, label: l.pluralChars(cur), sub: l.actionCurrent),
        for (final option in options)
          (
            value: option,
            label: l.pluralChars(option),
            sub: option <= 1200 ? l.aiLengthTight : (option <= 3000 ? l.aiLengthBalanced : l.aiLengthDetailed)
          ),
      ],
    );
    if (v == null) return;
    cfg.patchCompaction((c) => c.copyWith(targetChars: v));
  }

  Future<void> _pickHistoryImages(BuildContext context) async {
    const options = [0, 1, 2, 3, 4, 6, 8, 12];
    final cur = cfg.settings.historyImages;
    final l = context.l;
    final v = await showAiSelect<int>(
      context,
      title: l.aiHistoryImagesTitle,
      value: cur,
      options: [
        if (!options.contains(cur)) (value: cur, label: l.pluralImages(cur), sub: l.actionCurrent),
        for (final option in options)
          (
            value: option,
            label: option == 0 ? l.aiHistoryImagesOff : l.pluralImages(option),
            sub: option == 0
                ? l.aiHistoryImagesOffSub
                : (option <= 2 ? l.aiLengthTight : (option <= 4 ? l.aiLengthBalanced : l.aiLengthDetailed))
          ),
      ],
    );
    if (v == null) return;
    cfg.setHistoryImages(v);
  }
}

class _ChainOverview extends StatefulWidget {
  const _ChainOverview({required this.cfg, required this.active});

  final AiConfig cfg;
  final bool active;

  @override
  State<_ChainOverview> createState() => _ChainOverviewState();
}

class _ChainOverviewState extends State<_ChainOverview> {
  Timer? _refresh;

  void _refreshWhile(bool countingDown) {
    if (countingDown) {
      _refresh ??= Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    } else {
      _refresh?.cancel();
      _refresh = null;
    }
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _addNode() async {
    final cfg = widget.cfg;
    final picked = await showAiModelPicker(context, cfg: cfg, title: context.l.aiAddToChainTitle);
    if (!mounted || picked == null || picked.providerId.isEmpty || picked.modelId.isEmpty) return;
    cfg.addChainNode(picked.providerId, picked.modelId);
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.cfg;
    final gateway = cfg.gateway;
    final visible = widget.active && (ModalRoute.isCurrentOf(context) ?? true);
    return ListenableBuilder(
      listenable: gateway.health,
      builder: (context, _) {
        final p = context.p;
        final l = context.l;
        final settings = cfg.settings;
        final nodes = settings.chain;
        final plan = nodes.isEmpty ? null : gateway.plan();
        final statuses = [for (final node in nodes) _nodeHealth(cfg, gateway.health, node, l)];
        final cooling = <String, Duration>{
          if (settings.cooldownEnabled)
            for (var index = 0; index < nodes.length; index++)
              if (statuses[index].routeCooling case final left?) nodes[index].id: left,
        };
        _refreshWhile(visible &&
            (statuses.any((status) => status.countingDown) ||
                (plan?.skipped.any((skip) => _positive(skip.coolingLeft) != null) ?? false)));

        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ColoredBox(
            color: p.bg,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TgHeaderCell(
                l.aiChainHeader,
                trailing: nodes.isEmpty
                    ? null
                    : Text(l.aiChainActiveCount(activeChain(settings).length, nodes.length),
                        style: TextStyle(
                            color: p.subtitle,
                            fontSize: 14,
                            decoration: TextDecoration.none,
                            fontWeight: FontWeight.w400)),
              ),
              if (nodes.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(21, 8, 21, 14),
                  child: Text(l.aiChainEmptyHint,
                      style: TextStyle(
                          color: p.subtitle,
                          fontSize: 15,
                          height: 1.35,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400)),
                )
              else
                for (var index = 0; index < nodes.length; index++)
                  _NodeCell(
                      key: ValueKey('ai.node.${nodes[index].id}'),
                      cfg: cfg,
                      node: nodes[index],
                      index: index,
                      total: nodes.length,
                      status: statuses[index]),
              TgTextCell(icon: Ic.plus, title: l.aiAddModel, color: p.accent, divider: false, onTap: _addNode),
            ]),
          ),
          TgInfoCell(l.aiChainFooter),
          if (plan != null) AiRoutePreview(settings: settings, plan: plan, coolingByNode: cooling),
        ]);
      },
    );
  }
}

typedef _NodeHealth = ({String badge, int? ttft, bool healthy, bool countingDown, Duration? routeCooling});

Duration? _positive(Duration? duration) => duration != null && duration > Duration.zero ? duration : null;

bool _isHeld(TargetStatus status) =>
    _positive(status.coolingLeft) != null ||
    switch (status.state) {
      HealthState.cooling || HealthState.keyInvalid || HealthState.quota => true,
      _ => false,
    };

_NodeHealth _nodeHealth(AiConfig cfg, HealthBook health, ChainNode node, AppLocalizations l) {
  final provider = cfg.providerOf(node.providerId);
  final target = provider == null ? const TargetStatus() : health.statusOf(node.providerId, node.modelId);
  _NodeHealth unavailable(String badge) =>
      (badge: badge, ttft: target.lastTtftMs, healthy: false, countingDown: false, routeCooling: null);
  if (!node.enabled || provider?.enabled == false) return unavailable(l.aiHealthDisabled);
  if (provider == null) return unavailable(l.aiRouteProviderMissing);

  final keys = cfg.usableKeys(node.providerId);
  if (keys.isEmpty) return unavailable(l.aiHealthNoKey);
  final keyStates = [for (final key in keys) health.keyStatusOf(node.providerId, key.id)];
  TargetStatus? heldKey;
  if (keyStates.every(_isHeld)) {
    for (final key in keyStates) {
      final left = _positive(key.coolingLeft);
      final shortest = _positive(heldKey?.coolingLeft);
      if (heldKey == null || (left != null && (shortest == null || left < shortest))) heldKey = key;
    }
  }

  final status = heldKey ?? target;
  final left = _positive(status.coolingLeft);
  final targetLeft = _positive(target.coolingLeft);
  final routeCooling = targetLeft != null && (left == null || targetLeft > left) ? targetLeft : left;
  final cooling = left == null ? l.aiHealthCoolingLabel : l.aiHealthCooling(cooldownSeconds(left));
  final badge = switch (status.state) {
    HealthState.keyInvalid => left == null ? l.aiHealthInvalid : '${l.aiHealthInvalid} · $cooling',
    HealthState.quota => left == null ? l.aiHealthQuota : '${l.aiHealthQuota} · $cooling',
    HealthState.cooling => cooling,
    HealthState.ok || HealthState.unknown when left != null => cooling,
    HealthState.ok => l.aiHealthOk,
    HealthState.unknown => l.aiHealthUnknown,
  };
  return (
    badge: badge,
    ttft: target.lastTtftMs,
    healthy: status.state == HealthState.ok && left == null,
    countingDown: left != null,
    routeCooling: routeCooling
  );
}

class _NodeCell extends StatefulWidget {
  const _NodeCell(
      {super.key,
      required this.cfg,
      required this.node,
      required this.index,
      required this.total,
      required this.status});

  final AiConfig cfg;
  final ChainNode node;
  final int index;
  final int total;
  final _NodeHealth status;

  @override
  State<_NodeCell> createState() => _NodeCellState();
}

class _NodeCellState extends State<_NodeCell> {
  AiCancel? _probe;

  @override
  void dispose() {
    _probe?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final node = widget.node;
    final settings = widget.cfg.settings;
    final provider = findProvider(settings, node.providerId);
    final model = findModel(settings, node.providerId, node.modelId);
    final status = widget.status;
    final enabled = node.enabled && provider?.enabled == true;
    final caps = <String>[
      if ((model?.contextWindow ?? 0) > 0) formatTokens(model!.contextWindow),
      if (model?.reasoning ?? false) l.aiCapsReasoning,
      if (model?.vision ?? false) l.aiCapsVision,
      if (node.retries > 0) l.pluralRetries(node.retries),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: enabled ? 1 : .55,
        child: TgTextCell(
          leading: Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: enabled ? p.accent : p.unreadMuted),
            child: Text('${widget.index + 1}',
                style: TextStyle(
                    color: p.dark ? const Color(0xFF0F1A24) : const Color(0xFFFFFFFF),
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.none)),
          ),
          title: modelDisplayLabel(settings, node.providerId, node.modelId, () => l.relayAutoModel),
          subtitle: [provider?.name ?? node.providerId, ...caps].join(' · '),
          divider: false,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            TgSwitch(value: node.enabled, onChanged: (_) => widget.cfg.toggleChainNode(node.id)),
            Tooltip(
              message: l.aiNodeMore,
              child: Semantics(
                button: true,
                child: Tap(
                  onTap: _menu,
                  child:
                      SizedBox(width: 44, height: 48, child: Center(child: TgIcon(Ic.more, color: p.icon, size: 20))),
                ),
              ),
            ),
          ]),
          onTap: _menu,
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(72, 0, 21, 9),
        child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          TgChip(status.badge, accent: status.healthy),
          if (status.ttft case final ttft?)
            Text(l.aiHealthTtft(ttft),
                style: TextStyle(color: p.subtitle, fontSize: 11, decoration: TextDecoration.none)),
          if (_probe != null) TgChip(l.aiNodeTesting, accent: true),
        ]),
      ),
      Padding(
          padding: const EdgeInsets.only(left: 72), child: SizedBox(height: .5, child: ColoredBox(color: p.divider))),
    ]);
  }

  void _menu() {
    final cfg = widget.cfg;
    final node = widget.node;
    final rect = rectOf(context);
    final l = context.l;
    showTgMenu(context, anchor: Rect.fromLTWH(rect.right - 60, rect.top, 40, 48), items: [
      if (_probe == null) MenuItem(l.aiNodeTest, Ic.ai, _testNode),
      MenuItem(l.aiNodeEditParams, Ic.pencil, () => editAiNodeParams(context, cfg, node)),
      MenuItem(l.aiNodeDuplicate, Ic.copy, () => cfg.duplicateNode(node)),
      if (widget.index > 0) MenuItem(l.actionMoveUp, Ic.up, () => cfg.moveChainNode(node.id, -1)),
      if (widget.index < widget.total - 1) MenuItem(l.actionMoveDown, Ic.down, () => cfg.moveChainNode(node.id, 1)),
      MenuItem(l.aiChainMenuRetries, Ic.regen, _retries, value: L10n.number('#,##0').format(node.retries)),
      MenuItem(node.enabled ? l.actionDisable : l.actionEnable, node.enabled ? Ic.close : Ic.check,
          () => cfg.toggleChainNode(node.id)),
      const MenuItem.gap(),
      MenuItem(l.actionRemoveShort, Ic.trash, () => cfg.removeChainNode(node.id), danger: true),
    ]);
  }

  Future<void> _testNode() async {
    if (!mounted || _probe != null) return;
    final cfg = widget.cfg;
    final node = widget.node;
    final provider = cfg.providerOf(node.providerId);
    final l = context.l;
    if (provider == null || !provider.enabled) {
      showBulletin(context, provider == null ? l.provMissing : l.aiRouteProviderDisabled);
      return;
    }
    final keys = cfg.usableKeys(provider.id);
    if (keys.isEmpty) {
      showBulletin(context, l.provNoKeyFirst);
      return;
    }

    final gateway = cfg.gateway;
    final key = cfg.settings.cooldownEnabled
        ? keys.where((key) => !_isHeld(gateway.health.keyStatusOf(provider.id, key.id))).firstOrNull ?? keys.first
        : keys.first;
    final cancel = AiCancel();
    setState(() => _probe = cancel);
    try {
      final result = await gateway.probe(provider, keyId: key.id, node: node, cancel: cancel);
      if (!mounted || cancel.cancelled) return;
      final l = context.l;
      if (result.ok) {
        showBulletin(context, l.aiNodeTestOk(result.latencyMs));
      } else {
        final error = result.error;
        final message = error == null ? l.errorUnknown : describeErrorL10n(error);
        showBulletin(context, l.provTestFailed(redactSecrets(message, [...cfg.allSecrets, key.secret])));
      }
    } catch (_) {
      if (mounted && !cancel.cancelled) showBulletin(context, context.l.provTestFailed(context.l.errorUnknown));
    } finally {
      if (mounted) setState(() => _probe = null);
    }
  }

  Future<void> _retries() async {
    final l = context.l;
    final v = await showAiSelect<int>(
      context,
      title: l.aiRetriesTitle,
      value: widget.node.retries,
      options: [
        for (final count in const [0, 1, 2, 3, 4])
          (value: count, label: count == 0 ? l.aiRetriesNone : l.pluralRetries(count), sub: null)
      ],
    );
    if (v != null && mounted) widget.cfg.setChainRetries(widget.node.id, v);
  }
}

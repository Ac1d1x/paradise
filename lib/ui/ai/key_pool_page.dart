import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/errors.dart';
import '../../data/ai/health.dart';
import '../../data/ai/provider_model.dart';
import '../../data/ai/request_log.dart';
import '../../data/ai_config.dart';
import '../../l10n/x.dart';
import '../ai_model_picker.dart';
import '../ai_widgets.dart';
import '../tg_cells.dart';

Future<void> openKeyPool(BuildContext context, String providerId) async {
  await Navigator.of(context).push(TgRoute<void>(builder: (_) => _KeyPoolPage(providerId: providerId)));
}

String providerProbeModel(Provider provider) {
  final first = provider.models.firstOrNull;
  if (first != null) return first.id;
  return switch (provider.kind) {
    ProviderKind.anthropic => 'claude-haiku-4-5',
    ProviderKind.gemini => 'gemini-2.5-flash',
    _ => switch (Uri.tryParse(provider.baseUrl)?.host) {
        'api.deepseek.com' => 'deepseek-chat',
        'openrouter.ai' => 'openrouter/free',
        'api.siliconflow.cn' => 'deepseek-ai/DeepSeek-V3',
        _ => 'gpt-4o-mini',
      },
  };
}

enum _KeyAction { edit, test, delete }

typedef _KeyInput = ({String label, String secret});

class _KeyPoolPage extends StatefulWidget {
  const _KeyPoolPage({required this.providerId});

  final String providerId;

  @override
  State<_KeyPoolPage> createState() => _KeyPoolPageState();
}

class _KeyPoolPageState extends State<_KeyPoolPage> {
  ({String id, AiCancel cancel})? _probe;
  Timer? _countdown;

  @override
  void dispose() {
    _probe?.cancel.cancel();
    _countdown?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = context.ai;
    final l = context.l;
    final provider = config.providerOf(widget.providerId);
    final entries = config.keysOf(widget.providerId);

    return TgSettingsPage(
      title: l.aiKeyPool,
      builder: (context, controller) {
        if (provider == null) return Center(child: TgFootnote(l.provMissing));
        return ListenableBuilder(
          listenable: config.health,
          builder: (context, child) {
            final statuses = [for (final entry in entries) config.health.keyStatusOf(provider.id, entry.id)];
            _tickWhileCooling(statuses);
            return ListView(
              controller: controller,
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                TgGroup(header: provider.name, children: [
                  AiRow(icon: Ic.plus, title: l.aiKeyAdd, last: entries.isEmpty, onTap: () => _edit(config)),
                  for (final (index, entry) in entries.indexed)
                    _keyRow(config, entry, statuses[index], last: index == entries.length - 1),
                ]),
                if (entries.isEmpty) TgFootnote(l.aiKeyEmpty),
              ],
            );
          },
        );
      },
    );
  }

  void _tickWhileCooling(List<TargetStatus> statuses) {
    if (statuses.any(
        (status) => status.state == HealthState.cooling && (status.coolingLeft ?? Duration.zero) > Duration.zero)) {
      _countdown ??= Timer(const Duration(seconds: 1), () {
        _countdown = null;
        if (mounted) setState(() {});
      });
    } else {
      _countdown?.cancel();
      _countdown = null;
    }
  }

  Widget _keyRow(AiConfig config, KeyEntry entry, TargetStatus status, {required bool last}) {
    final l = context.l;
    final testing = _probe?.id == entry.id;
    final label = entry.label.isEmpty ? l.aiKeyDefault : entry.label;
    final mask = switch (entry.secret.length) {
      0 => l.humanNotSet,
      <= 8 => '********',
      _ => '****${entry.secret.substring(entry.secret.length - 4)}',
    };
    final health = switch (status.state) {
      HealthState.unknown => l.aiKeyUnknown,
      HealthState.ok => l.aiKeyHealthy,
      HealthState.keyInvalid => l.aiKeyInvalid,
      HealthState.quota => l.aiKeyQuota,
      HealthState.cooling => l.aiKeyCooling(((status.coolingLeft ?? Duration.zero).inMilliseconds + 999) ~/ 1000),
    };
    return AiRow(
      icon: Ic.key,
      title: label,
      subtitle: '$mask · ${testing ? l.provFetchBusy : health}',
      last: last,
      onTap: testing ? null : () => _actions(config, entry, label),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (!testing) TgIcon(Ic.more, color: context.p.subtitle, size: 18),
        const SizedBox(width: 8),
        IgnorePointer(
          ignoring: testing,
          child: Semantics(
            label: l.provEnabledTitle,
            toggled: entry.enabled,
            child: TgSwitch(
                value: entry.enabled,
                onChanged: (enabled) => config.patchKey(widget.providerId, entry.id, enabled: enabled)),
          ),
        ),
      ]),
    );
  }

  Future<void> _actions(AiConfig config, KeyEntry entry, String label) async {
    final l = context.l;
    final action = await showTgSheet<_KeyAction>(
        context,
        (sheetContext) => TgSheet(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TgHeaderCell(label),
                TgTextCell(
                    title: l.actionEdit, icon: Ic.pencil, onTap: () => Navigator.of(sheetContext).pop(_KeyAction.edit)),
                TgTextCell(
                  title: l.aiKeyTest,
                  icon: Ic.check2,
                  onTap: _probe == null && entry.secret.isNotEmpty
                      ? () => Navigator.of(sheetContext).pop(_KeyAction.test)
                      : null,
                ),
                TgTextCell(
                  title: l.actionDelete,
                  icon: Ic.trash,
                  color: context.p.danger,
                  divider: false,
                  onTap: () => Navigator.of(sheetContext).pop(_KeyAction.delete),
                ),
              ],
            )));
    if (!mounted || action == null) return;
    switch (action) {
      case _KeyAction.edit:
        await _edit(config, entry: entry);
      case _KeyAction.test:
        await _test(config, entry);
      case _KeyAction.delete:
        final confirmed = await showTgDialog<bool>(context, title: l.aiKeyDeleteTitle, actions: [
          DialogAction(l.actionCancel, false),
          DialogAction(l.actionDelete, true, danger: true),
        ]);
        if (mounted && confirmed == true) config.removeKey(widget.providerId, entry.id);
    }
  }

  Future<void> _edit(AiConfig config, {KeyEntry? entry}) async {
    final input = await showTgSheet<_KeyInput>(context, (_) => _KeyEditor(entry: entry));
    if (!mounted || input == null || config.providerOf(widget.providerId) == null) return;
    final label = input.label.isEmpty ? context.l.aiKeyDefault : input.label;
    if (entry == null) {
      config.addKey(widget.providerId, label: label, secret: input.secret);
    } else {
      config.patchKey(widget.providerId, entry.id,
          label: label, secret: input.secret.isEmpty || input.secret == entry.secret ? null : input.secret);
    }
  }

  Future<void> _test(AiConfig config, KeyEntry entry) async {
    final provider = config.providerOf(widget.providerId);
    if (_probe != null || provider == null || !config.keysOf(provider.id).any((key) => key.id == entry.id)) return;
    final l = context.l;
    final cancel = AiCancel();
    setState(() => _probe = (id: entry.id, cancel: cancel));

    String fail(AiError? error) {
      final reason = error?.message.trim() ?? '';
      final safe = redactSecrets(reason.isEmpty ? l.errorUnknown : reason, [...config.allSecrets, entry.secret]);
      return l.provTestFailed(String.fromCharCodes(safe.runes.take(200)));
    }

    String message;
    try {
      final result =
          await config.gateway.probe(provider, keyId: entry.id, model: providerProbeModel(provider), cancel: cancel);
      message = result.ok ? l.aiWizLatency(result.latencyMs) : fail(result.error);
    } on AiError catch (error) {
      message = fail(error);
    } catch (_) {
      message = l.provTestFailed(l.errorUnknown);
    }
    if (!mounted || cancel.cancelled || ModalRoute.of(context)?.isActive != true) return;
    setState(() => _probe = null);
    showBulletin(context, message);
  }
}

class _KeyEditor extends StatefulWidget {
  const _KeyEditor({this.entry});

  final KeyEntry? entry;

  @override
  State<_KeyEditor> createState() => _KeyEditorState();
}

class _KeyEditorState extends State<_KeyEditor> {
  late final _label = TextEditingController(text: widget.entry?.label);
  final _secret = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    _secret.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final editing = widget.entry != null;
    return TgSheet(
        child: SingleChildScrollView(
            child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TgHeaderCell(editing ? l.aiKeyEdit : l.aiKeyAdd),
        TgEditCell(controller: _label, label: l.aiKeyLabel, hint: l.aiKeyDefault, divider: true),
        TgEditCell(
            controller: _secret,
            label: l.provApiKey,
            hint: editing ? l.aiKeyKeepSecret : l.provPasteKey,
            obscure: true,
            divider: true),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _secret,
          builder: (context, value, child) => TgActionRow(
            label: l.actionSave,
            onTap: editing || value.text.trim().isNotEmpty
                ? () => Navigator.of(context).pop((label: _label.text.trim(), secret: value.text.trim()))
                : null,
          ),
        ),
      ],
    )));
  }
}

import 'package:flutter/widgets.dart';

import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/adapter.dart';
import '../../data/ai/endpoint_probe.dart';
import '../../data/ai/errors.dart';
import '../../data/ai/fetcher.dart';
import '../../data/ai/gateway.dart';
import '../../data/ai/provider_model.dart';
import '../../data/ai/request_log.dart';
import '../../data/ai_config.dart';
import '../../l10n/x.dart';
import '../ai_model_picker.dart';
import '../ai_widgets.dart';
import '../provider_detail_page.dart';
import '../tg_cells.dart';
import 'key_pool_page.dart' show providerProbeModel;

Future<void> openProviderWizard(BuildContext context) async {
  final id = await Navigator.of(context).push(TgRoute<String>(builder: (_) => const _ProviderWizard()));
  if (id != null && context.mounted) await openProviderDetail(context, id);
}

typedef _CheckResult = ({bool ok, String message});

class _ProviderWizard extends StatefulWidget {
  const _ProviderWizard();

  @override
  State<_ProviderWizard> createState() => _ProviderWizardState();
}

class _ProviderWizardState extends State<_ProviderWizard> {
  static final _presets = defaultAiSettings().providers.where((provider) => !provider.relay).toList();

  final _address = TextEditingController();
  final _secret = TextEditingController();
  Provider? _preset;
  ProviderKind? _protocolOverride;
  bool _advanced = false;
  String? _inputError;

  Provider? _draft;
  AiCancel? _cancel;
  _CheckResult? _connection;
  _CheckResult? _models;
  _CheckResult? _reply;
  bool _saved = false;

  ProviderKind get _protocol {
    final raw = _address.text.trim();
    final preset = _preset;
    return _protocolOverride ?? (preset != null && raw == preset.baseUrl ? preset.kind : guessProtocol(raw));
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _address.dispose();
    _secret.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final config = context.ai;
    final draft = _draft;
    return PopScope<String>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancel?.cancel();
      },
      child: TgSettingsPage(
        title: l.aiAddProviderTitle,
        builder: (context, controller) => ListView(
          controller: controller,
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom + 24),
          children: draft == null ? _form(context, config) : _checks(context, config, draft),
        ),
      ),
    );
  }

  List<Widget> _form(BuildContext context, AiConfig config) {
    final l = context.l;
    return [
      TgGroup(
        header: l.provConnection,
        children: [
          AiRow(icon: Ic.list, title: l.aiWizPreset, subtitle: _preset?.name ?? l.aiWizCustom, onTap: _pickPreset),
          TgEditCell(controller: _address, label: l.provBaseUrl, hint: 'https://api.example.com/v1', divider: true),
          TgEditCell(controller: _secret, label: l.provApiKey, hint: l.provPasteKey, obscure: true),
        ],
      ),
      const SizedBox(height: 12),
      TgGroup(children: [
        AiRow(
          icon: Ic.gear,
          title: l.aiTabAdvanced,
          trailing: TgIcon(_advanced ? Ic.up : Ic.down, color: context.p.subtitle, size: 18),
          last: !_advanced,
          onTap: () => setState(() => _advanced = !_advanced),
        ),
        if (_advanced)
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _address,
            builder: (context, value, child) => AiRow(
              icon: Ic.ai,
              title: l.provProtocol,
              subtitle: _protocolLabel(_protocol),
              last: true,
              onTap: _pickProtocol,
            ),
          ),
      ]),
      if (_inputError case final error?) TgFootnote(error),
      const SizedBox(height: 12),
      TgGroup(children: [TgActionRow(label: l.aiWizDetect, onTap: () => _detect(config))]),
    ];
  }

  List<Widget> _checks(BuildContext context, AiConfig config, Provider draft) {
    final l = context.l;
    final checking = _cancel != null;
    return [
      TgGroup(header: draft.name, children: [
        _checkRow(l.aiWizConnection, _connection, checking: checking && _connection == null),
        _checkRow(l.provModels, _models),
        _checkRow(l.aiWizReply, _reply, checking: checking && _models != null && _reply == null),
      ]),
      const SizedBox(height: 12),
      TgGroup(children: [
        if (_saved)
          TgActionRow(label: l.actionDone, onTap: () => Navigator.of(context).pop(draft.id))
        else if (checking)
          TgActionRow(label: l.actionCancel, onTap: _editDraft)
        else ...[
          TgActionRow(label: l.aiWizAddAnyway, onTap: () => _save(config, draft), divider: true),
          TgActionRow(label: l.actionRetry, onTap: () => _detect(config), divider: true),
          TgActionRow(label: l.actionEdit, onTap: _editDraft),
        ],
      ]),
    ];
  }

  Widget _checkRow(String title, _CheckResult? result, {bool checking = false}) {
    final palette = context.p;
    final l = context.l;
    final icon = result == null ? Ic.clock : (result.ok ? Ic.check2 : Ic.info);
    final color = result == null ? palette.subtitle : (result.ok ? palette.accent : palette.danger);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TgIcon(icon, color: color, size: 21),
        const SizedBox(width: 12),
        Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: palette.title, fontSize: 16, decoration: TextDecoration.none)),
          Text(
            result?.message ?? (checking ? l.aiWizChecking : l.aiWizWaiting),
            style: TextStyle(color: palette.subtitle, fontSize: 13, height: 1.3, decoration: TextDecoration.none),
          ),
        ])),
      ]),
    );
  }

  Future<void> _pickPreset() async {
    final l = context.l;
    final id = await showAiSelect<String>(
      context,
      title: l.aiWizPreset,
      value: _preset?.id ?? '',
      options: [
        for (final preset in _presets) (value: preset.id, label: preset.name, sub: preset.baseUrl),
        (value: '', label: l.aiWizCustom, sub: null),
      ],
    );
    if (!mounted || id == null || id == (_preset?.id ?? '')) return;
    setState(() {
      _preset = _presets.where((preset) => preset.id == id).firstOrNull;
      _address.text = _preset?.baseUrl ?? '';
      _protocolOverride = null;
      _inputError = null;
    });
  }

  Future<void> _pickProtocol() async {
    final kind = await showAiSelect<ProviderKind>(
      context,
      title: context.l.provProtocol,
      value: _protocol,
      options: [
        for (final kind in ProviderKind.values) (value: kind, label: _protocolLabel(kind), sub: null),
      ],
    );
    if (mounted && kind != null) setState(() => _protocolOverride = kind);
  }

  String _protocolLabel(ProviderKind kind) =>
      kind == ProviderKind.openaiChat ? context.l.aiWizOpenAiChat : providerKindLabel(kind);

  void _editDraft() {
    _cancel?.cancel();
    setState(() {
      _cancel = null;
      _draft = null;
    });
  }

  bool _checking(AiCancel cancel) => mounted && identical(_cancel, cancel) && !cancel.cancelled;

  Future<void> _detect(AiConfig config) async {
    if (_cancel != null || _saved) return;
    final l = context.l;
    final uri = Uri.tryParse(normalizeBaseUrl(_address.text));
    final key = _secret.text.trim();
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) {
      setState(() => _inputError = l.aiWizInvalidAddress);
      return;
    }
    if (key.isEmpty) {
      setState(() => _inputError = l.provNoKeyFirst);
      return;
    }

    var id = 'custom_${DateTime.now().microsecondsSinceEpoch}';
    while (config.providerOf(id) != null) {
      id = '${id}_';
    }
    final kind = _protocol;
    final draft = Provider.defaults(
      id: id,
      name: _preset?.name ?? uri.host,
      kind: kind,
      baseUrl: uri.toString(),
      chatPath: defaultChatPath(kind),
      authStyle: switch (kind) {
        ProviderKind.anthropic => AuthStyle.xApiKey,
        ProviderKind.gemini => AuthStyle.googHeader,
        _ => AuthStyle.bearer,
      },
    );
    final cancel = AiCancel();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _draft = draft;
      _cancel = cancel;
      _connection = _models = _reply = null;
      _inputError = null;
    });

    ModelListResult? listed;
    AiError? listError;
    try {
      listed = await config.gateway.listModels(draft, draftKey: key, cancel: cancel);
      listError = listed.error;
    } on AiError catch (error) {
      listError = error;
    } catch (_) {
      listError = null;
    }
    if (!_checking(cancel)) return;

    final connected = listed?.connected ?? ((listError?.status ?? 0) >= 100);
    final modelsOk = listed?.ok == true;
    final listFailure = _failure(l, config, key, listError, listed?.warning ?? l.provFetchFailed);
    if (listed != null && modelsOk) {
      draft.models = listed.models;
      draft.modelsFetchedAt = listed.fetchedAt;
      draft.modelsSource = listed.source;
    }
    setState(() {
      _connection = (ok: connected, message: connected ? l.provConnectionWorks : l.provTestFailed(listFailure));
      _models =
          (ok: modelsOk, message: modelsOk ? l.provCountModels(draft.models.length) : l.provTestFailed(listFailure));
    });

    ProbeResult? reply;
    AiError? replyError;
    try {
      reply = await config.gateway.probe(draft, draftKey: key, model: providerProbeModel(draft), cancel: cancel);
      replyError = reply.error;
    } on AiError catch (error) {
      replyError = error;
    } catch (_) {
      replyError = null;
    }
    if (!_checking(cancel)) return;
    final replied = reply?.ok == true;
    setState(() {
      _cancel = null;
      _reply = (
        ok: replied,
        message: replied
            ? l.aiWizLatency(reply!.latencyMs)
            : l.provTestFailed(_failure(l, config, key, replyError, l.errorUnknown)),
      );
    });
    if (connected && modelsOk && replied) await _save(config, draft);
  }

  String _failure(AppLocalizations l, AiConfig config, String key, AiError? error, String fallback) {
    final reason = error?.message.trim();
    final safe = redactSecrets(reason == null || reason.isEmpty ? fallback : reason, [...config.allSecrets, key]);
    final detail = String.fromCharCodes(safe.runes.take(240));
    return error?.status == 404 ? '$detail ${l.aiWizMissingV1}' : detail;
  }

  Future<void> _save(AiConfig config, Provider draft) async {
    if (_saved || ModalRoute.of(context)?.isCurrent != true) return;
    final l = context.l;
    setState(() => _saved = true);
    config.addProvider(draft);
    config.addKey(draft.id, label: l.aiKeyDefault, secret: _secret.text.trim());
    _secret.clear();

    final model = draft.models.firstOrNull;
    if (model == null || config.settings.chain.isNotEmpty) return;
    final add = await showTgDialog<bool>(
      context,
      title: l.aiWizSeedChain,
      message: l.aiWizSeedModel(model.id),
      actions: [DialogAction(l.actionCancel, false), DialogAction(l.actionAdd, true)],
    );
    if (mounted && add == true && config.providerOf(draft.id) != null && config.settings.chain.isEmpty) {
      config.addChainNode(draft.id, model.id);
    }
  }
}

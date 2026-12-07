import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/ai/adapter.dart';
import '../data/ai/errors.dart';
import '../data/ai/fetcher.dart';
import '../data/ai/provider_model.dart';
import '../data/ai/registry.dart';
import '../data/ai/request_log.dart';
import '../data/ai/tokenizer.dart';
import '../data/ai_config.dart';
import '../l10n/x.dart';
import 'ai/key_pool_page.dart';
import 'ai_model_picker.dart';
import 'ai_widgets.dart';
import 'tg_cells.dart';

Future<void> openProviderDetail(BuildContext context, String providerId) {
  Navigator.of(context).push(_ProviderRoute(providerId: providerId));
  return Future.value();
}

class _ProviderRoute extends PopupRoute<void> {
  _ProviderRoute({required this.providerId});

  final String providerId;

  @override
  Color? get barrierColor => const Color(0x00000000);
  @override
  bool get barrierDismissible => false;
  @override
  String? get barrierLabel => 'dismiss';
  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildPage(BuildContext context, Animation<double> a, Animation<double> s) => ProviderDetailPage(providerId: providerId);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> a, Animation<double> s, Widget child) => AnimatedBuilder(
        animation: a,
        child: child,
        builder: (_, ch) {
          final v = a.status == AnimationStatus.reverse ? Curves.easeIn.transform(a.value) : 1 - Curves.easeIn.transform(1 - a.value);
          return Opacity(opacity: a.value.clamp(0.0, 1.0), child: Transform.translate(offset: Offset(0, 40 * (1 - v)), child: ch));
        },
      );
}

/// Per provider screen: connection settings, model list and chain membership.
class ProviderDetailPage extends StatefulWidget {
  const ProviderDetailPage({super.key, required this.providerId});

  final String providerId;

  @override
  State<ProviderDetailPage> createState() => _ProviderDetailPageState();
}

class _ProviderDetailPageState extends State<ProviderDetailPage> {
  String _filter = '';
  AiCancel? _request;
  bool _fetching = false;
  String? _testSummary;
  bool _editingName = false;
  bool _advanced = false;

  bool get _busy => _request != null;

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final cfg = AiScope.of(context);
    final provider = findProvider(cfg.settings, widget.providerId);

    if (provider == null) {
      return ColoredBox(
        color: p.gray,
        child: Column(children: [
          _bar(context, l.provTitle),
          Expanded(child: Center(child: Text(l.provMissing, style: TextStyle(color: p.subtitle, fontSize: 14, decoration: TextDecoration.none)))),
        ]),
      );
    }

    final q = _filter.trim().toLowerCase();
    final keyCount = cfg.keysOf(provider.id).length;
    final visible = [
      ...provider.models.where((m) => q.isEmpty || m.id.toLowerCase().contains(q) || m.name.toLowerCase().contains(q)),
    ]..sort((a, b) {
        if (b.contextWindow != a.contextWindow) return b.contextWindow - a.contextWindow;
        return a.id.compareTo(b.id);
      });

    return ColoredBox(
      color: p.gray,
      child: Column(children: [
        _bar(context, provider.name),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            physics: const ClampingScrollPhysics(),
            children: [
              TgGroup(children: [
                TgCheckCell(
                  title: l.provEnabledTitle,
                  icon: Ic.check2,
                  value: provider.enabled,
                  onChanged: (enabled) => cfg.patchProvider(provider.id, (current) => current.enabled = enabled),
                  divider: false,
                ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                child: AiSearchBox(value: _filter, onChanged: (v) => setState(() => _filter = v), hint: l.provSearchHint),
              ),
              TgGroup(
                header: l.provConnection,
                children: [
                  if (_editingName)
                    _InlineNameField(
                      initial: provider.name,
                      onDone: (v) {
                        cfg.patchProvider(provider.id, (x) => x.name = v.trim().isEmpty ? provider.name : v.trim());
                        setState(() => _editingName = false);
                      },
                      onCancel: () => setState(() => _editingName = false),
                    )
                  else
                    AiRow(
                      icon: Ic.pencil,
                      title: l.provName,
                      subtitle: provider.name,
                      onTap: () => setState(() => _editingName = true),
                    ),
                  AiRow(
                    icon: Ic.ai,
                    title: l.provProtocol,
                    subtitle: _protocolLabel(provider.kind),
                    onTap: () => _pickKind(provider, cfg),
                  ),
                  AiRow(
                    icon: Ic.lock,
                    title: l.provAuthStyle,
                    subtitle: _authStyleLabel(provider.authStyle),
                    onTap: () => _pickAuthStyle(provider, cfg),
                  ),
                  AiRow(
                    icon: Ic.key,
                    title: l.aiKeyPool,
                    subtitle: keyCount == 0 ? l.aiKeyEmpty : l.aiKeyCount(keyCount),
                    onTap: () => openKeyPool(context, provider.id),
                  ),
                  AiRow(
                    icon: Ic.globe,
                    title: l.provBaseUrl,
                    subtitle: provider.baseUrl.isEmpty ? l.provBaseUrlEmpty : provider.baseUrl,
                    last: true,
                    onTap: () => _editText(l.provBaseUrl, provider.baseUrl, 'https://api.example.com/v1', (value) => cfg.patchProvider(provider.id, (current) => current.baseUrl = value)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TgGroup(children: [
                AiRow(
                  icon: Ic.gear,
                  title: l.aiTabAdvanced,
                  trailing: TgIcon(_advanced ? Ic.up : Ic.down, color: p.subtitle, size: 18),
                  last: !_advanced,
                  onTap: () => setState(() => _advanced = !_advanced),
                ),
                if (_advanced) ..._advancedRows(provider, cfg),
              ]),
              TgGroup(
                header: l.provModels,
                children: [
                  AiRow(
                    icon: Ic.storage,
                    title: l.provFetchModels,
                    subtitle: _fetching
                        ? l.provFetchBusy
                        : provider.modelsFetchedAt > 0
                            ? l.provFetchDone(provider.models.length, provider.modelsSource == ModelSource.api ? l.provSourceApi : l.provSourceCatalog)
                            : l.provFetchNever,
                    onTap: _busy ? null : () => _loadModels(provider, cfg),
                  ),
                  AiRow(
                    icon: Ic.check2,
                    title: l.provTest,
                    subtitle: _busy && !_fetching ? l.provFetchBusy : (_testSummary ?? l.provTestNever),
                    onTap: _busy ? null : () => _runTest(provider, cfg),
                  ),
                  AiRow(
                    icon: Ic.pencil,
                    title: l.provAddManual,
                    subtitle: l.provAddManualSub,
                    last: true,
                    onTap: () => _addManualModel(provider, cfg),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TgGroup(children: [
                AiRow(icon: Ic.copy, title: l.provEnabledDuplicate, onTap: () => _duplicate(provider, cfg)),
                AiRow(icon: Ic.share, title: l.provEnabledExport, last: true, onTap: () => _export(provider, cfg)),
              ]),
              if (visible.isNotEmpty)
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                    child: Text(l.provCountModels(provider.models.length), style: TextStyle(color: p.accent, fontSize: 15, fontWeight: FontWeight.w500, decoration: TextDecoration.none)),
                  ),
                  Container(color: p.bg, child: Column(children: [
                    for (final model in visible) _ModelRow(provider: provider, model: model, cfg: cfg),
                  ])),
                ]),
              if (cfg.settings.chain.any((n) => n.providerId == provider.id))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                  child: Text(l.provOnChain, style: TextStyle(color: p.accent, fontSize: 15, fontWeight: FontWeight.w500, decoration: TextDecoration.none)),
                ),
              if (cfg.settings.chain.any((n) => n.providerId == provider.id))
                Container(color: p.bg, child: Column(children: [
                  for (final node in cfg.settings.chain.where((n) => n.providerId == provider.id))
                    _InChainRow(node: node, cfg: cfg, providerEnabled: provider.enabled),
                ])),
              if (!provider.builtIn)
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Tap(
                    scale: .98,
                    onTap: () => _confirmDelete(context, provider, cfg),
                    child: SizedBox(
                      height: 50,
                      child: Center(child: Text(l.provDelete, style: TextStyle(color: p.danger, fontSize: 15, decoration: TextDecoration.none))),
                    ),
                  ),
                ),
              TgFootnote(l.provFootnote),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _bar(BuildContext context, String title) {
    final p = context.p;
    final mq = MediaQuery.of(context);
    return Container(
      color: p.bar,
      padding: EdgeInsets.only(top: mq.padding.top),
      height: mq.padding.top + 56,
      child: Row(children: [
        Tap(scale: .88, onTap: () => Navigator.of(context).maybePop(), child: SizedBox(width: 56, height: 56, child: Center(child: TgIcon(Ic.back, color: p.icon, size: 24)))),
        Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.title, fontSize: 20, fontWeight: FontWeight.w500, decoration: TextDecoration.none))),
        const SizedBox(width: 16),
      ]),
    );
  }

  List<Widget> _advancedRows(Provider provider, AiConfig cfg) {
    final l = context.l;

    AiRow textRow(Ic icon, String title, String raw, String hint, void Function(Provider, String) apply, {String? empty}) => AiRow(
      icon: icon,
      title: title,
      subtitle: raw.trim().isEmpty ? (empty ?? l.humanNotSet) : raw,
      onTap: () => _editText(title, raw, hint, (value) => cfg.patchProvider(provider.id, (current) => apply(current, value))),
    );

    AiRow pairsRow(String title, List<KeyValue> pairs, void Function(Provider, List<KeyValue>) apply, {bool last = false}) {
      final names = [for (final pair in pairs) if (pair.key.trim().isNotEmpty) pair.key.trim()];
      return AiRow(
        icon: Ic.list,
        title: title,
        subtitle: names.isEmpty ? l.provHeadersNone : names.join(', '),
        last: last,
        onTap: () => _editPairs(title, pairs, (value) => cfg.patchProvider(provider.id, (current) => apply(current, value))),
      );
    }

    return [
      AiRow(
        icon: Ic.file,
        title: l.provChatPath,
        subtitle: chatPathFor(provider),
        onTap: () => _editText(l.provChatPath, provider.chatPath, defaultChatPath(provider.kind),
            (value) => cfg.patchProvider(provider.id, (current) => current.chatPath = value)),
      ),
      textRow(Ic.storage, l.provEnabledModelsPath, provider.modelsPath, '/models', (current, value) => current.modelsPath = value),
      textRow(Ic.image, l.provEnabledImagesPath, provider.imagesPath, '/images/generations', (current, value) => current.imagesPath = value),
      textRow(Ic.music, l.provEnabledSpeechPath, provider.speechPath, '/audio/speech', (current, value) => current.speechPath = value),
      textRow(Ic.link, l.provSessionHeader, provider.sessionHeader, l.provSessionHeaderHint,
          (current, value) => current.sessionHeader = value, empty: l.provSessionHeaderEmpty),
      textRow(Ic.user, l.provUserAgent, provider.userAgent, l.provUserAgentHint,
          (current, value) => current.userAgent = value, empty: l.provUserAgentDefault),
      pairsRow(l.provExtraHeaders, provider.extraHeaders, (current, value) => current.extraHeaders = value),
      pairsRow(l.provEnabledExtraBody, provider.extraBody, (current, value) => current.extraBody = value, last: true),
    ];
  }

  Future<void> _editPairs(String title, List<KeyValue> initial, void Function(List<KeyValue>) apply) async {
    final l = context.l;
    final text = [for (final pair in initial) if (pair.key.trim().isNotEmpty) '${pair.key.trim()}: ${pair.value}'].join('\n');
    final value = await showTgInput(context, title: title, initial: text, hint: l.provHeadersHint, maxLines: 4);
    if (!mounted || value == null) return;
    final rows = <KeyValue>[];
    for (final line in value.split('\n')) {
      final separator = line.indexOf(':');
      if (separator <= 0) continue;
      final key = line.substring(0, separator).trim();
      if (key.isEmpty) continue;
      rows.add(KeyValue(key, line.substring(separator + 1).trim()));
    }
    apply(rows);
    showBulletin(context, l.provSaved);
  }

  Future<void> _pickAuthStyle(Provider provider, AiConfig cfg) async {
    final l = context.l;
    final v = await showAiSelect<AuthStyle>(
      context,
      title: l.provAuthStyle,
      value: provider.authStyle,
      options: [
        (value: AuthStyle.bearer, label: _authStyleLabel(AuthStyle.bearer), sub: l.provAuthBearerSub),
        (value: AuthStyle.xApiKey, label: _authStyleLabel(AuthStyle.xApiKey), sub: null),
        (value: AuthStyle.queryKey, label: _authStyleLabel(AuthStyle.queryKey), sub: l.provAuthQuerySub),
        (value: AuthStyle.googHeader, label: _authStyleLabel(AuthStyle.googHeader), sub: null),
      ],
    );
    if (!mounted || v == null || v == provider.authStyle) return;
    cfg.patchProvider(provider.id, (x) => x.authStyle = v);
  }

  Future<void> _editText(String title, String initial, String hint, void Function(String) apply) async {
    final value = await showTgInput(context, title: title, initial: initial, hint: hint);
    if (mounted && value != null) apply(value.trim());
  }

  Future<void> _pickKind(Provider provider, AiConfig cfg) async {
    final l = context.l;
    final v = await showAiSelect<ProviderKind>(
      context,
      title: l.provProtocol,
      value: provider.kind,
      options: [
        for (final kind in ProviderKind.values)
          (value: kind, label: _protocolLabel(kind), sub: kind == ProviderKind.openaiChat ? l.provProtocolSub : null),
      ],
    );
    if (!mounted || v == null || v == provider.kind) return;
    cfg.patchProvider(provider.id, (x) {
      x.kind = v;
      x.chatPath = defaultChatPath(v);
    });
  }

  String _protocolLabel(ProviderKind kind) =>
      kind == ProviderKind.openaiChat ? context.l.aiWizOpenAiChat : providerKindLabel(kind);

  bool _requestActive(AiCancel cancel) =>
      mounted && identical(_request, cancel) && !cancel.cancelled && ModalRoute.of(context)?.isActive != false;

  Future<void> _loadModels(Provider provider, AiConfig cfg) async {
    if (_busy) return;
    final l = context.l;
    final secrets = cfg.allSecrets.toList();
    final cancel = AiCancel();
    setState(() {
      _request = cancel;
      _fetching = true;
    });
    ModelListResult? result;
    String? warning;
    try {
      if (cfg.hasUsableKey(provider.id)) {
        result = await cfg.gateway.listModels(provider, cancel: cancel);
        warning = result.error?.message ?? result.warning;
      } else {
        warning = l.provNoKeyFirst;
      }
    } on AiError catch (error) {
      warning = error.message;
    } catch (_) {
      warning = l.provFetchFailed;
    }

    try {
      if (!mounted || !_requestActive(cancel) || !identical(cfg.providerOf(provider.id), provider)) return;
      if (result != null && result.ok) {
        final fetched = result;
        cfg.patchProvider(provider.id, (x) {
          x.models = fetched.models;
          x.modelsFetchedAt = fetched.fetchedAt;
          x.modelsSource = fetched.source;
        });
        showBulletin(context, l.provFetchedBulletin(fetched.models.length));
        return;
      }
      final fallback = provider.modelsSource == ModelSource.api && provider.models.isNotEmpty
          ? const <ModelMeta>[]
          : await catalogModels(provider.id);
      if (!mounted || !_requestActive(cancel) || !identical(cfg.providerOf(provider.id), provider)) return;
      if (fallback.isNotEmpty) {
        cfg.patchProvider(provider.id, (current) {
          current.models = mergeModels(current, fallback);
          current.modelsFetchedAt = result?.fetchedAt ?? DateTime.now().millisecondsSinceEpoch;
          current.modelsSource = ModelSource.catalog;
        });
      }
      final message = warning?.trim().isNotEmpty == true ? warning! : (fallback.isEmpty ? l.provFetchFailed : l.provUsingCatalog);
      showBulletin(context, _safeText(message, secrets));
    } finally {
      if (mounted) {
        setState(() {
          _request = null;
          _fetching = false;
        });
      }
    }
  }

  Future<void> _addManualModel(Provider provider, AiConfig cfg) async {
    final l = context.l;
    final id = await showTgInput(context, title: l.provAddManual, initial: '', hint: l.provModelIdHint);
    if (id == null || id.trim().isEmpty) return;
    final trimmed = id.trim();
    // a hand typed id is the case where models.dev helps most, so make sure
    // the remote feed is loaded before enriching it
    await warmCatalog();
    if (!mounted) return;
    final model = enrich(emptyModel(trimmed), provider.id);
    cfg.patchProvider(provider.id, (x) => x.models = [...x.models.where((m) => m.id != trimmed), model]);
    if (mounted) showBulletin(context, l.provAdded);
  }

  Future<void> _runTest(Provider provider, AiConfig cfg) async {
    final l = context.l;
    final keys = cfg.keysOf(provider.id).where((entry) => entry.secret.isNotEmpty).toList();
    if (keys.isEmpty) {
      setState(() => _testSummary = l.provTestFailed(l.provNoKeyFirst));
      return;
    }
    final selection = await showTgSheet<_ProbeSelection>(
      context, (_) => _ProbeOptions(provider: provider, keys: keys),
    );
    if (!mounted || selection == null || _busy) return;
    final current = cfg.providerOf(provider.id);
    if (current == null) return;
    final keyId = selection.keyId;
    final hasKey = keyId == null
        ? cfg.hasUsableKey(current.id)
        : cfg.keysOf(current.id).any((entry) => entry.id == keyId && entry.secret.isNotEmpty);
    if (!hasKey) {
      setState(() => _testSummary = l.provTestFailed(l.provNoKeyFirst));
      return;
    }

    final cancel = AiCancel();
    final secrets = cfg.allSecrets.toList();
    setState(() {
      _request = cancel;
      _testSummary = null;
    });

    String failure(AiError? error) {
      final reason = error?.message.trim() ?? '';
      return l.provTestFailed(_safeText(reason.isEmpty ? l.errorUnknown : reason, secrets));
    }

    String summary;
    try {
      final result = await cfg.gateway.probe(
        current,
        keyId: keyId,
        model: selection.model ?? providerProbeModel(current),
        cancel: cancel,
      );
      final reply = _safeText(result.replySnippet?.trim() ?? '', secrets, maxLength: 40);
      summary = result.ok ? l.provTestOk(reply.isEmpty ? l.provConnectionWorks : reply) : failure(result.error);
    } on AiError catch (error) {
      summary = failure(error);
    } catch (_) {
      summary = failure(null);
    }
    if (!_requestActive(cancel)) return;
    setState(() {
      _request = null;
      _testSummary = summary;
    });
  }

  void _duplicate(Provider provider, AiConfig cfg) {
    var id = 'custom_${DateTime.now().microsecondsSinceEpoch}';
    while (cfg.providerOf(id) != null) {
      id = '${id}_';
    }
    final copy = provider.copy(id: id, builtIn: false)..name = context.l.provEnabledCopyName(provider.name);
    cfg.addProvider(copy);
    openProviderDetail(context, id);
  }

  Future<void> _export(Provider provider, AiConfig cfg) async {
    final secrets = cfg.allSecrets.toList();
    String safe(String value) => redactSecrets(value, secrets);
    String endpoint(String value, {bool absolute = false}) {
      final uri = Uri.tryParse(value.trim());
      if (uri == null || (uri.hasAuthority && uri.host.isEmpty)) return '';
      final web = uri.scheme == 'http' || uri.scheme == 'https';
      if ((absolute || uri.hasScheme) && (!web || uri.host.isEmpty)) return '';
      final clean = Uri(
        scheme: uri.hasScheme ? uri.scheme : null,
        host: uri.hasAuthority ? uri.host : null,
        port: uri.hasPort ? uri.port : null,
        path: uri.path,
      ).toString();
      return safe(clean) == clean ? clean : '';
    }

    final json = {
      'id': safe(provider.id),
      'name': safe(provider.name),
      'kind': kindWire(provider.kind),
      'enabled': provider.enabled,
      'baseUrl': endpoint(provider.baseUrl, absolute: true),
      'modelsPath': endpoint(provider.modelsPath),
      'chatPath': endpoint(chatPathFor(provider)),
      'imagesPath': endpoint(provider.imagesPath),
      'speechPath': endpoint(provider.speechPath),
      'models': [
        for (final model in provider.models)
          {...model.toJson(), 'id': safe(model.id), 'name': safe(model.name)},
      ],
      'modelsSource': sourceWire(provider.modelsSource),
      'modelsFetchedAt': provider.modelsFetchedAt,
      if (provider.net case final net?) 'net': net.toJson(),
    };
    final l = context.l;
    try {
      await Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(json)));
      if (mounted) showBulletin(context, l.humanCopiedClipboard);
    } on PlatformException {
      if (mounted) showBulletin(context, l.errorUnknown);
    }
  }

  Future<void> _confirmDelete(BuildContext context, Provider provider, AiConfig cfg) async {
    final l = context.l;
    final ok = await showTgDialog<bool>(
      context,
      title: l.provDeleteTitle(provider.name),
      message: l.provDeleteMessage,
      actions: [DialogAction(l.actionCancel, false), DialogAction(l.actionDelete, true, danger: true)],
    );
    if (ok != true) return;
    cfg.removeProvider(provider.id);
    if (context.mounted) {
      showBulletin(context, l.provDeleted);
      Navigator.of(context).maybePop();
    }
  }
}

String _safeText(String value, Iterable<String> secrets, {int maxLength = 200}) =>
    String.fromCharCodes(redactSecrets(value, secrets).runes.take(maxLength));

String _authStyleLabel(AuthStyle style) => switch (style) {
      AuthStyle.bearer => 'Authorization: Bearer',
      AuthStyle.xApiKey => 'x-api-key',
      AuthStyle.queryKey => '?key=',
      AuthStyle.googHeader => 'x-goog-api-key',
    };

typedef _ProbeSelection = ({String? keyId, String? model});

class _ProbeOptions extends StatefulWidget {
  const _ProbeOptions({required this.provider, required this.keys});

  final Provider provider;
  final List<KeyEntry> keys;

  @override
  State<_ProbeOptions> createState() => _ProbeOptionsState();
}

class _ProbeOptionsState extends State<_ProbeOptions> {
  final _model = TextEditingController();
  String _keyId = '';

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final selected = widget.keys.where((entry) => entry.id == _keyId).firstOrNull;
    final models = widget.provider.models;
    return TgSheet(child: SingleChildScrollView(child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TgHeaderCell(l.provTest),
        AiRow(icon: Ic.key, title: l.provApiKey, subtitle: selected == null ? l.aiKeyAutomatic : _label(selected), onTap: _pickKey),
        if (models.isNotEmpty)
          AiRow(icon: Ic.storage, title: l.provModels, onTap: _pickModel),
        TgEditCell(controller: _model, label: l.provModelIdHint, hint: providerProbeModel(widget.provider), divider: true),
        TgActionRow(
          label: l.aiKeyRunTest,
          onTap: selected != null || widget.keys.any((entry) => entry.enabled) ? () {
            final model = _model.text.trim();
            Navigator.of(context).pop((keyId: selected?.id, model: model.isEmpty ? null : model));
          } : null,
        ),
      ],
    )));
  }

  String _label(KeyEntry entry) => entry.label.isEmpty ? context.l.aiKeyDefault : entry.label;

  Future<void> _pickKey() async {
    final l = context.l;
    final id = await showAiSelect<String>(
      context,
      title: l.provApiKey,
      value: _keyId,
      options: [
        (value: '', label: l.aiKeyAutomatic, sub: null),
        for (final entry in widget.keys) (value: entry.id, label: _label(entry), sub: entry.enabled ? null : l.aiKeyDisabled),
      ],
    );
    if (mounted && id != null) setState(() => _keyId = id);
  }

  Future<void> _pickModel() async {
    final id = await showAiSelect<String>(
      context,
      title: context.l.provModels,
      value: _model.text,
      options: [for (final model in widget.provider.models) (value: model.id, label: model.id, sub: null)],
    );
    if (mounted && id != null) _model.text = id;
  }
}

class _InlineNameField extends StatefulWidget {
  const _InlineNameField({required this.initial, required this.onDone, required this.onCancel});

  final String initial;
  final ValueChanged<String> onDone;
  final VoidCallback onCancel;

  @override
  State<_InlineNameField> createState() => _InlineNameFieldState();
}

class _InlineNameFieldState extends State<_InlineNameField> {
  late final TextEditingController _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    return Container(
      height: 52,
      color: p.bg,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Row(children: [
        Expanded(child: TgEdit(controller: _ctl, hint: l.aiAddProviderHint, style: TextStyle(color: p.title, fontSize: 16, decoration: TextDecoration.none), onSubmitted: widget.onDone)),
        Tap(scale: .95, onTap: () => widget.onDone(_ctl.text), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10), child: Text(l.actionSave, style: TextStyle(color: p.accent, fontSize: 14, fontWeight: FontWeight.w600, decoration: TextDecoration.none)))),
        Tap(scale: .95, onTap: widget.onCancel, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10), child: Text(l.actionCancel, style: TextStyle(color: p.accent, fontSize: 14, decoration: TextDecoration.none)))),
      ]),
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({required this.provider, required this.model, required this.cfg});

  final Provider provider;
  final ModelMeta model;
  final AiConfig cfg;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final node = cfg.settings.chain.where((n) => n.providerId == provider.id && n.modelId == model.id).firstOrNull;

    return Tap(
      highlight: true,
      onTap: () {
        if (node != null) {
          cfg.toggleChainNode(node.id);
        } else {
          cfg.addChainNode(provider.id, model.id);
        }
      },
      child: Container(
        color: p.bg,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(model.id, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.title, fontSize: 14, fontWeight: FontWeight.w600, decoration: TextDecoration.none)),
              const SizedBox(height: 4),
              Wrap(spacing: 7, runSpacing: 3, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(l.provWindow(formatTokens(model.contextWindow)), style: TextStyle(color: p.subtitle, fontSize: 11.5, decoration: TextDecoration.none)),
                if (model.maxOutput > 0) Text(l.provOut(formatTokens(model.maxOutput)), style: TextStyle(color: p.subtitle, fontSize: 11.5, decoration: TextDecoration.none)),
                if (model.reasoning) AiTag(l.aiCapsReasoning),
                if (model.vision) AiTag(l.aiCapsVision),
                if (model.video) AiTag(l.aiCapsVideo),
                if (model.textToImage) AiTag(l.provTagImage),
                if (model.contextWindow == 0) AiTag(l.provTagUnknownWindow),
              ]),
            ]),
          ),
          TgIcon(node != null ? Ic.check : Ic.plus, color: provider.enabled && node != null && node.enabled ? p.accent : p.subtitle, size: 20),
        ]),
      ),
    );
  }
}

class _InChainRow extends StatelessWidget {
  const _InChainRow({required this.node, required this.cfg, required this.providerEnabled});

  final ChainNode node;
  final AiConfig cfg;
  final bool providerEnabled;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    return Container(
      color: p.bg,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(children: [
        Expanded(child: Text(node.modelId, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: providerEnabled ? p.title : p.subtitle, fontSize: 13.5, decoration: TextDecoration.none))),
        Text(providerEnabled && node.enabled ? l.provChainNodeMetaOn(node.retries) : l.provChainNodeMeta(node.retries), style: TextStyle(color: p.subtitle, fontSize: 11.5, decoration: TextDecoration.none)),
        Tap(scale: .9, onTap: () => cfg.removeChainNode(node.id), child: Padding(padding: const EdgeInsets.only(left: 12), child: TgIcon(Ic.close, color: p.subtitle, size: 18))),
      ]),
    );
  }
}

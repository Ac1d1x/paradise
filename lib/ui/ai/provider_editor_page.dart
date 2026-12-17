import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../core/anim.dart';
import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/errors.dart';
import '../../data/ai/schema.dart';
import '../../data/ai/tokenizer.dart';
import '../../data/ai_config.dart';
import '../../l10n/errors.dart';
import '../../l10n/x.dart';
import '../ai_model_picker.dart';
import '../ai_widgets.dart';
import '../tg_cells.dart';

Future<void> openProviderEditor(BuildContext context, String providerId) =>
    Navigator.of(context)
        .push(TgRoute(builder: (_) => ProviderEditorPage(providerId: providerId)));

/// Unified single-screen modern gateway editor:
/// Connection -> Multi-Key Pool (with bulk import) -> Models (with per-model protocol override)
/// -> Gateway Compatibility & Advanced Overrides (JSON extraBody, headers, timeouts).
class ProviderEditorPage extends StatefulWidget {
  const ProviderEditorPage({super.key, required this.providerId});

  final String providerId;

  @override
  State<ProviderEditorPage> createState() => _ProviderEditorPageState();
}

class _ProviderEditorPageState extends State<ProviderEditorPage> {
  String _modelFilter = '';
  bool _showAdvanced = false;
  bool _fetching = false;
  bool _probing = false;
  String? _statusBanner;
  bool _statusOk = true;
  AiCancel? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  String _mask(String secret) {
    if (secret.length <= 8) return '••••••••';
    return '${secret.substring(0, 4)}••••${secret.substring(secret.length - 4)}';
  }

  Future<void> _fetchModels(AiConfig cfg, Provider prov) async {
    _cancel?.cancel();
    final cancel = AiCancel();
    _cancel = cancel;
    setState(() {
      _fetching = true;
      _statusBanner = null;
    });
    final res = await cfg.gateway.listModels(prov, cancel: cancel);
    if (!mounted) return;
    setState(() => _fetching = false);
    if (res.ok) {
      cfg.patchProvider(
        prov.id,
        (p) => p.copyWith(
          models: res.models,
          modelsFetchedAt: res.fetchedAt,
          modelsSource: res.source,
        ),
      );
      setState(() {
        _statusOk = true;
        _statusBanner = context.l.provFetchedCount(res.models.length);
      });
    } else {
      setState(() {
        _statusOk = false;
        _statusBanner = res.warning ??
            (res.error != null ? describeErrorL10n(res.error!) : 'Failed');
      });
    }
  }

  Future<void> _probe(
    AiConfig cfg,
    Provider prov, {
    String? keyId,
  }) async {
    _cancel?.cancel();
    final cancel = AiCancel();
    _cancel = cancel;
    setState(() {
      _probing = true;
      _statusBanner = null;
    });
    final res = await cfg.gateway.probe(prov, keyId: keyId, cancel: cancel);
    if (!mounted) return;
    setState(() {
      _probing = false;
      _statusOk = res.ok;
      _statusBanner = res.ok
          ? context.l.provConnectedLatency(res.latencyMs)
          : describeErrorL10n(res.error!);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cfg = AiScope.of(context);
    final p = context.p;
    final l = context.l;
    final prov = findProvider(cfg.settings, widget.providerId);

    if (prov == null) {
      return TgSettingsPage(
        title: l.provTitle,
        builder: (_, __) => Center(
          child: Text(
            l.provMissing,
            style: TextStyle(color: p.subtitle, decoration: TextDecoration.none),
          ),
        ),
      );
    }

    final keys = cfg.keysOf(prov.id);
    final q = _modelFilter.trim().toLowerCase();
    final models = [
      for (final m in prov.models)
        if (q.isEmpty ||
            m.id.toLowerCase().contains(q) ||
            m.displayName.toLowerCase().contains(q))
          m,
    ];
    final poolModelIds = {
      for (final e in cfg.settings.pool)
        if (e.providerId == prov.id) e.modelId: e.id,
    };

    return TgSettingsPage(
      title: prov.name,
      builder: (context, _) => ListView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 44),
        children: [
          const SizedBox(height: 12),
          TgExpandable(
            expanded: _statusBanner != null,
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: (_statusOk ? p.accent : p.danger).withAlpha(24),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _statusBanner ?? '',
                style: TextStyle(
                  color: _statusOk ? p.accent : p.danger,
                  fontSize: 13.5,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),

          // ── 1. Connection ─────────────────────────────────────────────────
          TgSection(
            header: l.provConnection,
            children: [
              TgCheckCell(
                icon: Ic.check2,
                title: l.provEnabledTitle,
                value: prov.enabled,
                onChanged: (v) =>
                    cfg.patchProvider(prov.id, (x) => x.copyWith(enabled: v)),
              ),
              TgTextCell(
                icon: Ic.pencil,
                title: l.provName,
                subtitle: prov.name,
                onTap: () async {
                  final v = await showTgInput(
                    context,
                    title: l.provName,
                    initial: prov.name,
                  );
                  if (v != null && v.trim().isNotEmpty) {
                    cfg.patchProvider(
                      prov.id,
                      (x) => x.copyWith(name: v.trim()),
                    );
                  }
                },
              ),
              TgTextCell(
                icon: Ic.ai,
                title: l.provDefaultProtocol,
                subtitle: protocolShortLabel(prov.protocol),
                onTap: () async {
                  final picked = await showAiSelect<ApiProtocol>(
                    context,
                    title: l.provDefaultProtocol,
                    value: prov.protocol,
                    options: [
                      for (final proto in ApiProtocol.values)
                        (
                          value: proto,
                          label: protocolShortLabel(proto),
                          sub: defaultChatPath(proto),
                        ),
                    ],
                  );
                  if (picked != null) {
                    cfg.patchProvider(
                      prov.id,
                      (x) => x.copyWith(protocol: picked),
                    );
                  }
                },
              ),
              TgTextCell(
                icon: Ic.link,
                title: 'Base URL',
                subtitle: prov.baseUrl.isEmpty
                    ? l.provBaseUrlTapHint
                    : prov.baseUrl,
                onTap: () async {
                  final v = await showTgInput(
                    context,
                    title: 'Base URL',
                    initial: prov.baseUrl,
                    hint: 'https://api.openai.com/v1',
                  );
                  if (v != null) {
                    cfg.patchProvider(
                      prov.id,
                      (x) => x.copyWith(baseUrl: normalizeBaseUrl(v)),
                    );
                  }
                },
              ),
              TgTextCell(
                icon: Ic.lock,
                title: l.provAuthStyle,
                subtitle: _authLabel(prov),
                onTap: () => _pickAuth(context, cfg, prov),
              ),
              TgTextCell(
                icon: Ic.check,
                iconColor: p.accent,
                title: _probing ? l.provTesting : l.provTest,
                divider: false,
                onTap: _probing ? null : () => _probe(cfg, prov),
              ),
            ],
          ),

          // ── 2. Multi-Key Pool ─────────────────────────────────────────────
          TgSection(
            header: l.provKeyPoolHeader(keys.length),
            footer: l.provKeyPoolFooter,
            children: [
              for (var i = 0; i < keys.length; i++)
                _keyRow(context, cfg, prov, keys[i], i, keys.length),
              TgTextCell(
                icon: Ic.plus,
                iconColor: p.accent,
                title: l.provAddSingleKey,
                onTap: () => _addSingleKey(context, cfg, prov.id),
              ),
              TgTextCell(
                icon: Ic.list,
                iconColor: p.accent,
                title: l.provBulkImportKeys,
                divider: false,
                onTap: () => _bulkImportKeys(context, cfg, prov.id),
              ),
            ],
          ),

          // ── 3. Models ─────────────────────────────────────────────────────
          TgSection(
            header: l.provModelsHeader(prov.models.length),
            children: [
              TgTextCell(
                icon: Ic.download,
                iconColor: p.accent,
                title: _fetching ? l.provFetching : l.provFetchFromEndpoint,
                onTap: _fetching ? null : () => _fetchModels(cfg, prov),
              ),
              TgTextCell(
                icon: Ic.plus,
                iconColor: p.accent,
                title: l.provAddManual,
                divider: prov.models.isNotEmpty,
                onTap: () => _addManualModel(context, cfg, prov),
              ),
              TgExpandable(
                expanded: prov.models.length > 6,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: AiSearchBox(
                    value: _modelFilter,
                    onChanged: (v) => setState(() => _modelFilter = v),
                    hint: l.provSearchHint,
                  ),
                ),
              ),
              for (var i = 0; i < models.length; i++)
                _modelRow(
                  context,
                  cfg,
                  prov,
                  models[i],
                  poolEntryId: poolModelIds[models[i].id],
                  last: i == models.length - 1,
                ),
            ],
          ),

          // ── 4. Modern Gateway Compat & Advanced ───────────────────────────
          TgSection(
            header: l.provCompatHeader,
            children: [
              TgCheckCell(
                icon: Ic.gear,
                title: l.provShowAdvanced,
                value: _showAdvanced,
                divider: _showAdvanced,
                onChanged: (v) => setState(() => _showAdvanced = v),
              ),
              TgExpandable(
                expanded: _showAdvanced,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TgTextCell(
                      title: l.provInstructionRole,
                      value: prov.compat.instructionRole.name,
                      onTap: () async {
                        final v = await showAiSelect<InstructionRole>(
                          context,
                          title: l.provInstructionRole,
                          value: prov.compat.instructionRole,
                          options: [
                            for (final r in InstructionRole.values)
                              (value: r, label: r.name, sub: null),
                          ],
                        );
                        if (v != null) {
                          cfg.patchProvider(
                            prov.id,
                            (x) => x.copyWith(
                              compat: x.compat.copyWith(instructionRole: v),
                            ),
                          );
                        }
                      },
                    ),
                    TgTextCell(
                      title: l.provMaxTokensField,
                      value: prov.compat.maxTokensField.name,
                      onTap: () async {
                        final v = await showAiSelect<MaxTokensField>(
                          context,
                          title: l.provMaxTokensField,
                          value: prov.compat.maxTokensField,
                          options: [
                            for (final f in MaxTokensField.values)
                              (value: f, label: f.name, sub: null),
                          ],
                        );
                        if (v != null) {
                          cfg.patchProvider(
                            prov.id,
                            (x) => x.copyWith(
                              compat: x.compat.copyWith(maxTokensField: v),
                            ),
                          );
                        }
                      },
                    ),
                    TgTextCell(
                      title: l.provReasoningDialect,
                      value: prov.compat.reasoningStyle.name,
                      onTap: () async {
                        final v = await showAiSelect<ReasoningStyle>(
                          context,
                          title: l.provReasoningDialect,
                          value: prov.compat.reasoningStyle,
                          options: [
                            for (final r in ReasoningStyle.values)
                              (value: r, label: r.name, sub: null),
                          ],
                        );
                        if (v != null) {
                          cfg.patchProvider(
                            prov.id,
                            (x) => x.copyWith(
                              compat: x.compat.copyWith(reasoningStyle: v),
                            ),
                          );
                        }
                      },
                    ),
                    TgCheckCell(
                      title: l.provStreamUsage,
                      value: prov.compat.streamUsage,
                      onChanged: (v) => cfg.patchProvider(
                        prov.id,
                        (x) => x.copyWith(
                          compat: x.compat.copyWith(streamUsage: v),
                        ),
                      ),
                    ),
                    TgCheckCell(
                      title: l.provPromptCache,
                      value: prov.compat.promptCache,
                      onChanged: (v) => cfg.patchProvider(
                        prov.id,
                        (x) => x.copyWith(
                          compat: x.compat.copyWith(promptCache: v),
                        ),
                      ),
                    ),
                    TgTextCell(
                      title: l.provSessionHeader,
                      subtitle: prov.compat.sessionHeader.isEmpty
                          ? l.provNotSet
                          : prov.compat.sessionHeader,
                      onTap: () async {
                        final v = await showTgInput(
                          context,
                          title: l.provSessionHeader,
                          initial: prov.compat.sessionHeader,
                          hint: 'x-session-id',
                        );
                        if (v != null) {
                          cfg.patchProvider(
                            prov.id,
                            (x) => x.copyWith(
                              compat: x.compat.copyWith(sessionHeader: v.trim()),
                            ),
                          );
                        }
                      },
                    ),
                    TgTextCell(
                      title: l.provEndpointPaths,
                      subtitle:
                          'chat: ${prov.chatPath.isEmpty ? defaultChatPath(prov.protocol) : prov.chatPath} · models: ${prov.modelsPath}',
                      onTap: () => _editPaths(context, cfg, prov),
                    ),
                    TgTextCell(
                      title: l.provTimeoutOverride,
                      subtitle: prov.timeout == null
                          ? l.aiPoolInherit
                          : '${prov.timeout!.connectMs ~/ 1000}s / ${prov.timeout!.firstEventMs ~/ 1000}s / ${prov.timeout!.idleMs ~/ 1000}s / ${prov.timeout!.totalMs ~/ 1000}s',
                      onTap: () => _editTimeout(context, cfg, prov),
                    ),
                    TgTextCell(
                      title: l.provExtraHeaders,
                      subtitle: prov.headers.isEmpty
                          ? l.aiHeadersNone
                          : prov.headers.keys.join(', '),
                      onTap: () => _editHeaders(context, cfg, prov),
                    ),
                    TgTextCell(
                      title: l.provExtraBodyJson,
                      subtitle: prov.extraBody.isEmpty
                          ? '{}'
                          : jsonEncode(prov.extraBody),
                      onTap: () => _editExtraBody(context, cfg, prov),
                    ),
                    TgTextCell(
                      title: 'User-Agent',
                      subtitle: prov.userAgent.isEmpty
                          ? l.aiPoolInherit
                          : prov.userAgent,
                      divider: false,
                      onTap: () async {
                        final v = await showTgInput(
                          context,
                          title: 'User-Agent',
                          initial: prov.userAgent,
                        );
                        if (v != null) {
                          cfg.patchProvider(
                            prov.id,
                            (x) => x.copyWith(userAgent: v.trim()),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),

          // ── 5. Actions ────────────────────────────────────────────────────
          TgSection(
            children: [
              TgTextCell(
                icon: Ic.copy,
                title: l.provEnabledDuplicate,
                divider: !prov.relay,
                onTap: () {
                  cfg.cloneProvider(prov.id);
                  showBulletin(context, l.provCloned);
                },
              ),
              if (!prov.relay)
                TgTextCell(
                  icon: Ic.trash,
                  iconColor: p.danger,
                  title: l.provDelete,
                  divider: false,
                  onTap: () async {
                    final ok = await showTgDialog<bool>(
                      context,
                      title: l.provDeleteConfirmTitle,
                      message: l.provDeleteConfirmMsg,
                      actions: [
                        DialogAction(l.actionCancel, false),
                        DialogAction(l.actionDelete, true, danger: true),
                      ],
                    );
                    if (ok == true && context.mounted) {
                      cfg.removeProvider(prov.id);
                      Navigator.of(context).pop();
                    }
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _keyRow(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
    ApiKeyEntry key,
    int index,
    int total,
  ) {
    final p = context.p;
    return Tap(
      scale: .995,
      onTap: () => _openKeyActions(context, cfg, prov, key, index, total),
      child: Container(
        color: p.bg,
        padding: const EdgeInsets.fromLTRB(24, 10, 21, 10),
        child: Row(children: [
          TgIcon(
            Ic.key,
            color: key.enabled ? p.accent : p.subtitle,
            size: 18,
          ),
          const SizedBox(width: 30),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  key.label.isEmpty ? 'Key #${index + 1}' : key.label,
                  style: TextStyle(
                    color: key.enabled ? p.title : p.subtitle,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _mask(key.secret),
                  style: TextStyle(
                    color: p.subtitle,
                    fontSize: 12.5,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
          TgSwitch(
            value: key.enabled,
            onChanged: (v) => cfg.patchKey(prov.id, key.id, enabled: v),
          ),
        ]),
      ),
    );
  }

  Future<void> _openKeyActions(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
    ApiKeyEntry key,
    int index,
    int total,
  ) async {
    final l = context.l;
    final action = await showAiSelect<String>(
      context,
      title: key.label.isEmpty ? 'Key #${index + 1}' : key.label,
      value: '',
      options: [
        (value: 'test', label: l.aiKeyTest, sub: null),
        (value: 'edit', label: l.provKeyEdit, sub: null),
        if (index > 0) (value: 'up', label: l.provKeyMoveUp, sub: null),
        if (index < total - 1)
          (value: 'down', label: l.provKeyMoveDown, sub: null),
        (value: 'delete', label: l.provKeyDelete, sub: null),
      ],
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case 'test':
        await _probe(cfg, prov, keyId: key.id);
      case 'up':
        cfg.moveKey(prov.id, key.id, -1);
      case 'down':
        cfg.moveKey(prov.id, key.id, 1);
      case 'delete':
        cfg.removeKey(prov.id, key.id);
      case 'edit':
        final label = await showTgInput(
          context,
          title: l.provKeyLabelTitle,
          initial: key.label,
        );
        if (label != null) cfg.patchKey(prov.id, key.id, label: label);
        if (!context.mounted) return;
        final secret = await showTgInput(
          context,
          title: 'API Key',
          initial: key.secret,
          obscure: true,
        );
        if (secret != null && secret.trim().isNotEmpty) {
          cfg.patchKey(prov.id, key.id, secret: secret);
        }
    }
  }

  Future<void> _addSingleKey(
    BuildContext context,
    AiConfig cfg,
    String providerId,
  ) async {
    final secret = await showTgInput(
      context,
      title: 'API Key',
      hint: 'sk-...',
      obscure: true,
    );
    if (secret == null || secret.trim().isEmpty) return;
    final count = cfg.keysOf(providerId).length + 1;
    cfg.addKey(providerId, label: 'Key #$count', secret: secret.trim());
  }

  Future<void> _bulkImportKeys(
    BuildContext context,
    AiConfig cfg,
    String providerId,
  ) async {
    final l = context.l;
    final text = await showTgInput(
      context,
      title: l.provBulkImportTitle,
      hint: l.provBulkImportHint,
      maxLines: 8,
    );
    if (text == null || text.trim().isEmpty) return;
    final n = cfg.importKeys(providerId, text);
    if (context.mounted) {
      showBulletin(context, l.provBulkImported(n));
    }
  }

  Widget _modelRow(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
    ModelEntry model, {
    required String? poolEntryId,
    required bool last,
  }) {
    final p = context.p;
    final l = context.l;
    final inPool = poolEntryId != null;
    final proto = resolveProtocol(prov, model);
    final parts = <String>[
      if (model.protocolOverride != null) protocolShortLabel(proto),
      if (model.contextWindow > 0) formatTokens(model.contextWindow),
      if (model.vision) 'Vision',
      if (model.reasoning) 'Think',
      if (!model.tools) 'NoTools',
      if (!model.streaming) 'NoStream',
    ];
    return Tap(
      scale: .995,
      onTap: () => showTgSheet<void>(
        context,
        (_) => _ModelEditorSheet(
          cfg: cfg,
          provider: prov,
          model: model,
        ),
      ),
      child: Container(
        color: p.bg,
        padding: const EdgeInsets.fromLTRB(72, 10, 21, 10),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  model.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.title,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none,
                  ),
                ),
                if (parts.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    parts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.subtitle,
                      fontSize: 12,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Tap(
            scale: .95,
            onTap: () {
              if (inPool) {
                cfg.removePoolEntry(poolEntryId);
              } else {
                cfg.addPoolEntry(prov.id, model.id);
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: inPool ? p.accent.withAlpha(28) : p.gray,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                inPool ? l.provInPool : l.provAddToPoolShort,
                style: TextStyle(
                  color: inPool ? p.accent : p.subtitle,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Future<void> _addManualModel(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
  ) async {
    final id = await showTgInput(
      context,
      title: context.l.provModelIdInput,
      hint: 'gpt-4o / claude-sonnet-4-5',
    );
    if (id == null || id.trim().isEmpty) return;
    cfg.upsertModel(
      prov.id,
      ModelEntry(id: id.trim(), source: ModelSource.manual),
    );
  }

  String _authLabel(Provider prov) => switch (prov.authMode) {
        AuthMode.bearer => 'Authorization: Bearer',
        AuthMode.xApiKey => 'x-api-key',
        AuthMode.queryKey => 'Query ?key=',
        AuthMode.customHeader =>
          '${prov.authHeader.isEmpty ? 'Header' : prov.authHeader} (${prov.authPrefix})',
      };

  Future<void> _pickAuth(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
  ) async {
    final l = context.l;
    final mode = await showAiSelect<AuthMode>(
      context,
      title: l.provAuthStyle,
      value: prov.authMode,
      options: [
        (value: AuthMode.bearer, label: 'Authorization: Bearer', sub: null),
        (value: AuthMode.xApiKey, label: 'x-api-key', sub: 'Anthropic'),
        (value: AuthMode.queryKey, label: 'Query ?key=', sub: null),
        (
          value: AuthMode.customHeader,
          label: l.provAuthCustom,
          sub: null,
        ),
      ],
    );
    if (mode == null) return;
    if (mode == AuthMode.customHeader && context.mounted) {
      final header = await showTgInput(
        context,
        title: l.provAuthHeaderName,
        initial: prov.authHeader.isEmpty ? 'X-API-Key' : prov.authHeader,
      );
      if (header == null) return;
      if (!context.mounted) return;
      final prefix = await showTgInput(
        context,
        title: l.provAuthPrefix,
        initial: prov.authPrefix,
        hint: 'Bearer ',
      );
      cfg.patchProvider(
        prov.id,
        (x) => x.copyWith(
          authMode: mode,
          authHeader: header.trim(),
          authPrefix: prefix ?? '',
        ),
      );
      return;
    }
    cfg.patchProvider(prov.id, (x) => x.copyWith(authMode: mode));
  }

  Future<void> _editPaths(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
  ) async {
    final l = context.l;
    final target = await showAiSelect<String>(
      context,
      title: l.provEndpointPaths,
      value: '',
      options: [
        (
          value: 'chat',
          label: 'Chat',
          sub: prov.chatPath.isEmpty ? defaultChatPath(prov.protocol) : prov.chatPath,
        ),
        (value: 'models', label: 'Models', sub: prov.modelsPath),
        (value: 'images', label: 'Images', sub: prov.imagesPath),
      ],
    );
    if (target == null || !context.mounted) return;
    switch (target) {
      case 'chat':
        final v = await showTgInput(
          context,
          title: l.provChatPathTitle,
          initial: prov.chatPath,
          hint: defaultChatPath(prov.protocol),
        );
        if (v != null) {
          cfg.patchProvider(prov.id, (x) => x.copyWith(chatPath: v.trim()));
        }
      case 'models':
        final v = await showTgInput(
          context,
          title: l.provModelsPathTitle,
          initial: prov.modelsPath,
          hint: '/models',
        );
        if (v != null) {
          cfg.patchProvider(prov.id, (x) => x.copyWith(modelsPath: v.trim()));
        }
      case 'images':
        final v = await showTgInput(
          context,
          title: l.provImagesPathTitle,
          initial: prov.imagesPath,
          hint: '/images/generations',
        );
        if (v != null) {
          cfg.patchProvider(prov.id, (x) => x.copyWith(imagesPath: v.trim()));
        }
    }
  }

  Future<void> _editTimeout(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
  ) async {
    final l = context.l;
    final t = prov.timeout;
    final initial = t == null
        ? ''
        : '${t.connectMs ~/ 1000}, ${t.firstEventMs ~/ 1000}, ${t.idleMs ~/ 1000}, ${t.totalMs ~/ 1000}';
    final raw = await showTgInput(
      context,
      title: l.provTimeoutOverrideTitle,
      initial: initial,
      hint: l.provTimeoutOverrideHint,
    );
    if (raw == null) return;
    if (raw.trim().isEmpty) {
      cfg.patchProvider(prov.id, (x) => x.copyWith(timeout: null));
      return;
    }
    final nums = raw
        .split(RegExp(r'[,，\s]+'))
        .map((e) => int.tryParse(e.trim()))
        .whereType<int>()
        .toList();
    if (nums.isEmpty) return;
    final policy = TimeoutPolicy.fromJson(
      {
        'connectMs': nums[0] * 1000,
        if (nums.length > 1) 'firstEventMs': nums[1] * 1000,
        if (nums.length > 2) 'idleMs': nums[2] * 1000,
        if (nums.length > 3) 'totalMs': nums[3] * 1000,
      },
      partial: true,
    );
    cfg.patchProvider(prov.id, (x) => x.copyWith(timeout: policy));
  }

  Future<void> _editHeaders(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
  ) async {
    final initial =
        prov.headers.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    final raw = await showTgInput(
      context,
      title: context.l.aiGlobalHeaders,
      initial: initial,
      hint: context.l.aiHeadersHint,
      maxLines: 5,
    );
    if (raw == null) return;
    final map = <String, String>{};
    for (final line in raw.split('\n')) {
      final sep = line.indexOf(':');
      if (sep <= 0) continue;
      final k = line.substring(0, sep).trim();
      if (k.isNotEmpty) map[k] = line.substring(sep + 1).trim();
    }
    cfg.patchProvider(prov.id, (x) => x.copyWith(headers: map));
  }

  Future<void> _editExtraBody(
    BuildContext context,
    AiConfig cfg,
    Provider prov,
  ) async {
    final l = context.l;
    final initial = prov.extraBody.isEmpty
        ? ''
        : const JsonEncoder.withIndent('  ').convert(prov.extraBody);
    final raw = await showTgInput(
      context,
      title: l.provExtraBodyJsonTitle,
      initial: initial,
      hint: '{"service_tier": "auto"}',
      maxLines: 8,
    );
    if (raw == null) return;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      cfg.patchProvider(prov.id, (x) => x.copyWith(extraBody: const {}));
      return;
    }
    try {
      final parsed = jsonDecode(trimmed);
      if (parsed is! Map) throw const FormatException('Root must be a JSON object');
      cfg.patchProvider(
        prov.id,
        (x) => x.copyWith(extraBody: parsed.cast<String, dynamic>()),
      );
    } catch (e) {
      if (context.mounted) {
        showBulletin(context, l.provInvalidJson('$e'));
      }
    }
  }
}

class _ModelEditorSheet extends StatelessWidget {
  const _ModelEditorSheet({
    required this.cfg,
    required this.provider,
    required this.model,
  });

  final AiConfig cfg;
  final Provider provider;
  final ModelEntry model;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    return ListenableBuilder(
      listenable: cfg,
      builder: (context, _) {
        final cur = findModel(cfg.settings, provider.id, model.id) ?? model;
        return TgSheet(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.78,
            ),
            child: TgIconColumn(
              enabled: true,
              child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                  child: Text(
                    cur.id,
                    style: TextStyle(
                      color: p.title,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                TgTextCell(
                  title: l.provModelDisplayName,
                  value: cur.displayName,
                  onTap: () async {
                    final v = await showTgInput(
                      context,
                      title: l.provModelDisplayName,
                      initial: cur.name,
                    );
                    if (v != null) {
                      cfg.upsertModel(provider.id, cur.copyWith(name: v.trim()));
                    }
                  },
                ),
                TgTextCell(
                  title: l.provModelProtocolOverride,
                  value: cur.protocolOverride == null
                      ? l.provModelInheritProvider
                      : protocolShortLabel(cur.protocolOverride!),
                  onTap: () async {
                    final picked = await showAiSelectOptional<ApiProtocol>(
                      context,
                      title: l.provModelProtocolOverride,
                      value: cur.protocolOverride,
                      options: [
                        (value: null, label: l.provModelInheritProvider, sub: null),
                        for (final proto in ApiProtocol.values)
                          (
                            value: proto,
                            label: protocolShortLabel(proto),
                            sub: defaultChatPath(proto),
                          ),
                      ],
                    );
                    if (picked == null) return;
                    cfg.upsertModel(
                      provider.id,
                      cur.copyWith(protocolOverride: picked.value),
                    );
                  },
                ),
                TgTextCell(
                  title: l.provModelContextWindow,
                  value: cur.contextWindow > 0 ? '${cur.contextWindow}' : 'Auto',
                  onTap: () async {
                    final v = await showTgInput(
                      context,
                      title: l.provModelContextWindow,
                      initial: cur.contextWindow > 0 ? '${cur.contextWindow}' : '',
                      hint: '128000',
                    );
                    if (v != null) {
                      cfg.upsertModel(
                        provider.id,
                        cur.copyWith(
                          contextWindow: int.tryParse(v.trim()) ?? 0,
                        ),
                      );
                    }
                  },
                ),
                TgTextCell(
                  title: l.provModelMaxOutput,
                  value: cur.maxOutput > 0 ? '${cur.maxOutput}' : 'Auto',
                  onTap: () async {
                    final v = await showTgInput(
                      context,
                      title: l.provModelMaxOutput,
                      initial: cur.maxOutput > 0 ? '${cur.maxOutput}' : '',
                      hint: '8192',
                    );
                    if (v != null) {
                      cfg.upsertModel(
                        provider.id,
                        cur.copyWith(maxOutput: int.tryParse(v.trim()) ?? 0),
                      );
                    }
                  },
                ),
                TgCheckCell(
                  title: l.provModelVision,
                  value: cur.vision,
                  onChanged: (v) =>
                      cfg.upsertModel(provider.id, cur.copyWith(vision: v)),
                ),
                TgCheckCell(
                  title: l.provModelPdf,
                  value: capsOf(cfg.settings, provider.id, cur.id).pdf,
                  onChanged: (v) =>
                      cfg.upsertModel(provider.id, cur.copyWith(pdf: v)),
                ),
                TgCheckCell(
                  title: l.provModelVideo,
                  value: cur.video,
                  onChanged: (v) =>
                      cfg.upsertModel(provider.id, cur.copyWith(video: v)),
                ),
                TgCheckCell(
                  title: l.provModelReasoning,
                  value: cur.reasoning,
                  onChanged: (v) =>
                      cfg.upsertModel(provider.id, cur.copyWith(reasoning: v)),
                ),
                TgCheckCell(
                  title: l.provModelTools,
                  value: cur.tools,
                  onChanged: (v) =>
                      cfg.upsertModel(provider.id, cur.copyWith(tools: v)),
                ),
                TgCheckCell(
                  title: l.provModelStreaming,
                  value: cur.streaming,
                  onChanged: (v) =>
                      cfg.upsertModel(provider.id, cur.copyWith(streaming: v)),
                ),
                TgCheckCell(
                  title: l.provModelTextToImage,
                  value: cur.textToImage,
                  onChanged: (v) => cfg.upsertModel(
                    provider.id,
                    cur.copyWith(textToImage: v),
                  ),
                ),
                TgTextCell(
                  icon: Ic.trash,
                  iconColor: p.danger,
                  title: l.provModelDelete,
                  divider: false,
                  onTap: () {
                    cfg.removeModel(provider.id, cur.id);
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
            ),
          ),
        );
      },
    );
  }
}

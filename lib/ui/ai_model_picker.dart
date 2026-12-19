import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/provider_icons.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/ai/schema.dart';
import '../data/ai/tokenizer.dart';
import '../data/ai_config.dart';
import '../l10n/x.dart';
import 'ai_widgets.dart';

class AiScope extends InheritedNotifier<AiConfig> {
  const AiScope({super.key, required AiConfig config, required super.child})
      : super(notifier: config);

  static AiConfig of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AiScope>()!.notifier!;

  static AiConfig read(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<AiScope>()!.widget
              as AiScope)
          .notifier!;
}

extension AiScopeExt on BuildContext {
  AiConfig get ai => AiScope.of(this);
}

class PickedModel {
  const PickedModel({required this.providerId, required this.modelId});
  final String providerId;
  final String modelId;
}

String autoModelLabel(AppLocalizations l) => l.relayAutoModel;

/// Concise summary shown under the top-level AI settings row.
String aiProviderSummary(AiConfig cfg, AppLocalizations l) {
  final active = activePool(cfg.settings);
  if (active.isEmpty) {
    return cfg.hasAnyKey() ? l.aiSummaryNoNodes : l.aiSummaryNoKey;
  }
  final first = active.first;
  final p = findProvider(cfg.settings, first.providerId);
  final name = modelDisplayLabel(
    cfg.settings,
    first.providerId,
    first.modelId,
    () => autoModelLabel(l),
  );
  if (active.length == 1) {
    return '${p?.name ?? first.providerId}${l.listSep}$name';
  }
  return '${p?.name ?? first.providerId}${l.listSep}$name (+${active.length - 1})';
}

class AiSearchBox extends StatefulWidget {
  const AiSearchBox({
    super.key,
    required this.value,
    required this.onChanged,
    required this.hint,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String hint;

  @override
  State<AiSearchBox> createState() => _AiSearchBoxState();
}

class _AiSearchBoxState extends State<AiSearchBox> {
  late final TextEditingController _ctl =
      TextEditingController(text: widget.value);
  final FocusNode _focus = FocusNode();

  @override
  void didUpdateWidget(AiSearchBox old) {
    super.didUpdateWidget(old);
    if (widget.value != _ctl.text) _ctl.text = widget.value;
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: p.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.divider, width: .6),
      ),
      child: Row(children: [
        TgIcon(Ic.search, color: p.subtitle, size: 17),
        const SizedBox(width: 8),
        Expanded(
          child: EditableText(
            controller: _ctl,
            focusNode: _focus,
            style: TextStyle(color: p.title, fontSize: 15),
            cursorColor: p.accent,
            backgroundCursorColor: p.selector,
            onChanged: widget.onChanged,
          ),
        ),
        if (widget.value.isNotEmpty)
          Tap(
            onTap: () {
              _ctl.clear();
              widget.onChanged('');
            },
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: TgIcon(Ic.close, color: p.subtitle, size: 16),
            ),
          ),
      ]),
    );
  }
}

/// Modal model picker across all enabled providers with usable keys.
Future<PickedModel?> showAiModelPicker(
  BuildContext context, {
  required AiConfig cfg,
  required String title,
  bool allowFollowChain = false,
  PickedModel? current,
  String? followTitle,
  String? followSubtitle,
}) =>
    showTgSheet<PickedModel>(
      context,
      (_) => _ModelPickerSheet(
        cfg: cfg,
        title: title,
        allowFollow: allowFollowChain,
        current: current,
        followTitle: followTitle,
        followSubtitle: followSubtitle,
      ),
    );

class _ModelPickerSheet extends StatefulWidget {
  const _ModelPickerSheet({
    required this.cfg,
    required this.title,
    required this.allowFollow,
    this.current,
    this.followTitle,
    this.followSubtitle,
  });

  final AiConfig cfg;
  final String title;
  final bool allowFollow;
  final PickedModel? current;
  final String? followTitle;
  final String? followSubtitle;

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final q = _query.trim().toLowerCase();
    final providers = [
      for (final prov in widget.cfg.settings.providers)
        if (prov.enabled && widget.cfg.hasUsableKey(prov.id)) prov,
    ];

    final rows = <({Provider prov, ModelEntry model})>[];
    for (final prov in providers) {
      for (final m in prov.models) {
        if (q.isNotEmpty &&
            !m.id.toLowerCase().contains(q) &&
            !m.displayName.toLowerCase().contains(q) &&
            !prov.name.toLowerCase().contains(q)) {
          continue;
        }
        rows.add((prov: prov, model: m));
      }
      if (prov.relay && !prov.models.any((m) => m.id == 'auto')) {
        if (q.isEmpty ||
            'auto'.contains(q) ||
            prov.name.toLowerCase().contains(q)) {
          rows.add((
            prov: prov,
            model: const ModelEntry(id: 'auto', name: 'auto'),
          ));
        }
      }
    }

    return TgSheet(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Text(
                widget.title,
                style: TextStyle(
                  color: p.title,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: AiSearchBox(
                value: _query,
                onChanged: (v) => setState(() => _query = v),
                hint: l.provSearchHint,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: [
                  if (widget.allowFollow)
                    _pickTile(
                      context,
                      title: widget.followTitle ?? l.personaModelGlobal,
                      subtitle:
                          widget.followSubtitle ?? l.personaModelGlobalSub,
                      selected: widget.current != null &&
                          widget.current!.providerId.isEmpty,
                      onTap: () => Navigator.of(context)
                          .pop(const PickedModel(providerId: '', modelId: '')),
                    ),
                  if (rows.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 28,
                        horizontal: 16,
                      ),
                      child: Text(
                        providers.isEmpty
                            ? l.aiSummaryNoKey
                            : l.aiNoModelsAvailable,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: p.subtitle,
                          fontSize: 14,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    )
                  else
                    for (final item in rows)
                      _pickTile(
                        context,
                        providerName: item.prov.name,
                        providerUrl: item.prov.baseUrl,
                        title: item.prov.relay && item.model.id == 'auto'
                            ? autoModelLabel(l)
                            : item.model.displayName,
                        subtitle:
                            '${item.prov.name}${l.listSep}${protocolShortLabel(resolveProtocol(item.prov, item.model))}'
                            '${item.model.contextWindow > 0 ? '${l.listSep}${formatTokens(item.model.contextWindow)}' : ''}',
                        tags: [
                          if (item.model.vision) 'Vision',
                          if (item.model.reasoning) 'Think',
                          if (!item.model.tools) 'No Tools',
                        ],
                        selected: widget.current?.providerId == item.prov.id &&
                            widget.current?.modelId == item.model.id,
                        onTap: () => Navigator.of(context).pop(PickedModel(
                          providerId: item.prov.id,
                          modelId: item.model.id,
                        )),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pickTile(
    BuildContext context, {
    String? providerName,
    String? providerUrl,
    required String title,
    required String subtitle,
    List<String> tags = const [],
    bool selected = false,
    required VoidCallback onTap,
  }) {
    final p = context.p;
    return Tap(
      scale: .99,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: p.bg,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? p.accent : p.divider,
            width: selected ? 1 : .5,
          ),
        ),
        child: Row(children: [
          if (providerName != null) ...[
            ProviderAvatar(
              name: providerName,
              baseUrl: providerUrl ?? '',
              color: p.accent,
              size: 30,
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.title,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.subtitle,
                    fontSize: 12.5,
                    decoration: TextDecoration.none,
                  ),
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 4,
                    children: [for (final t in tags) AiTag(t)],
                  ),
                ],
              ],
            ),
          ),
          if (selected) ...[
            const SizedBox(width: 8),
            TgIcon(Ic.check, color: p.accent, size: 18),
          ],
        ]),
      ),
    );
  }
}

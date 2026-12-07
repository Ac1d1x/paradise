import 'package:flutter/widgets.dart';

import '../../core/anim.dart';
import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/provider_model.dart';
import '../../data/ai_config.dart';
import '../../l10n/x.dart';
import '../ai_widgets.dart';
import '../tg_cells.dart';

typedef _Edits = ({ModelParams params, NetPolicy? net});

Future<void> editAiNodeParams(BuildContext context, AiConfig cfg, ChainNode node) async {
  final settings = cfg.settings;
  final result = await showTgSheet<_Edits>(
    context,
    (_) => _ParamsSheet(
      node: node,
      initialNet: node.net ?? const NetPolicy.override(),
      inheritedNet: settings.net.merge(cfg.providerOf(node.providerId)?.net),
      inheritedTemperature: settings.temperature,
      inheritedMaxOutput: settings.maxOutput,
    ),
  );
  if (result == null || !context.mounted) return;
  cfg.patchNode(node.id, params: result.params, net: result.net, inheritNet: result.net == null);
}

Future<NetPolicy?> showAiTimeoutSheet(BuildContext context, NetPolicy net) async {
  final result = await showTgSheet<_Edits>(
    context,
    (_) => _ParamsSheet(initialNet: net, inheritedNet: const NetPolicy()),
  );
  return result?.net;
}

enum _Timeout {
  connectMs(5000, 120000),
  firstEventMs(10000, 600000),
  idleMs(10000, 600000),
  totalMs(30000, 3600000);

  const _Timeout(this.min, this.max);

  final int min;
  final int max;

  int read(NetPolicy net) => switch (this) {
        connectMs => net.connectMs,
        firstEventMs => net.firstEventMs,
        idleMs => net.idleMs,
        totalMs => net.totalMs,
      };

  String label(AppLocalizations l) => switch (this) {
        connectMs => l.aiNetConnect,
        firstEventMs => l.aiNetFirstEvent,
        idleMs => l.aiNetIdle,
        totalMs => l.aiNetTotal,
      };
}

String _reasoningLabel(AppLocalizations l, ReasoningEffort effort) => switch (effort) {
      ReasoningEffort.auto => l.aiNodeReasoningAuto,
      ReasoningEffort.off => l.aiNodeReasoningOff,
      ReasoningEffort.low => l.aiNodeReasoningLow,
      ReasoningEffort.medium => l.aiNodeReasoningMedium,
      ReasoningEffort.high => l.aiNodeReasoningHigh,
    };

class _ParamsSheet extends StatefulWidget {
  const _ParamsSheet({
    required this.initialNet,
    required this.inheritedNet,
    this.node,
    this.inheritedTemperature,
    this.inheritedMaxOutput = 0,
  });

  final ChainNode? node;
  final NetPolicy initialNet;
  final NetPolicy inheritedNet;
  final double? inheritedTemperature;
  final int inheritedMaxOutput;

  @override
  State<_ParamsSheet> createState() => _ParamsSheetState();
}

class _ParamsSheetState extends State<_ParamsSheet> {
  bool get _isNode => widget.node != null;
  late final _temperature = TextEditingController(text: widget.node?.params.temperature?.toString());
  late final _maxOutput = TextEditingController(text: widget.node?.params.maxOutput?.toString());
  late final _topP = TextEditingController(text: widget.node?.params.topP?.toString());
  late ReasoningEffort _reasoning = widget.node?.params.reasoning ?? ReasoningEffort.auto;
  late final _timeouts = {
    for (final field in _Timeout.values)
      field: TextEditingController(
          text: _isNode && field.read(widget.initialNet) == 0 ? '' : field.read(widget.initialNet).toString()),
  };
  String? _error;

  @override
  void dispose() {
    for (final controller in [_temperature, _maxOutput, _topP, ..._timeouts.values]) {
      controller.dispose();
    }
    super.dispose();
  }

  num? _number(TextEditingController controller, String label, num min, num max,
      {bool integer = false, bool allowZero = false}) {
    final text = controller.text.trim();
    if (text.isEmpty) return null;
    final value = integer ? int.tryParse(text, radix: 10) : double.tryParse(text.replaceAll(',', '.'));
    if (value == null || !value.isFinite || (!(allowZero && value == 0) && (value < min || value > max))) {
      throw FormatException(context.l.aiNetRange(label, '$min', '$max'));
    }
    return value;
  }

  void _save() {
    final l = context.l;
    try {
      final params = _isNode
          ? ModelParams(
              temperature: _number(_temperature, l.aiTemperature, 0, 2)?.toDouble(),
              maxOutput: _number(_maxOutput, l.aiMaxOutput, 0, 2147483647, integer: true)?.toInt(),
              topP: _number(_topP, l.aiNodeTopP, 0, 1)?.toDouble(),
              reasoning: _reasoning,
            )
          : ModelParams.none;
      final values = {
        for (final field in _Timeout.values)
          field.name: _number(_timeouts[field]!, field.label(l), field.min, field.max,
              integer: true, allowZero: _isNode || field == _Timeout.totalMs),
      };
      final net = _isNode && values.values.every((value) => value == null || value == 0)
          ? null
          : NetPolicy.fromJson(values, partial: _isNode);
      Navigator.of(context).pop((params: params, net: net));
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Future<void> _pickReasoning() async {
    final l = context.l;
    FocusScope.of(context).unfocus();
    final picked = await showAiSelect<ReasoningEffort>(
      context,
      title: l.aiNodeReasoning,
      value: _reasoning,
      options: [
        for (final effort in ReasoningEffort.values) (value: effort, label: _reasoningLabel(l, effort), sub: null)
      ],
    );
    if (picked != null && mounted) setState(() => _reasoning = picked);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final p = context.p;
    String netHint(_Timeout field) {
      final value = field.read(widget.inheritedNet);
      final label = value == 0 ? l.aiNetUnlimited : '$value';
      return _isNode ? l.aiNodeInherited(label) : label;
    }

    return TgSheet(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_isNode) TgHeaderCell(l.aiNodeEditParams),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  if (_isNode) ...[
                    _NumberField(
                        key: const ValueKey('ai.node.temperature'),
                        controller: _temperature,
                        label: l.aiTemperature,
                        hint: l.aiNodeInherited('${widget.inheritedTemperature}'),
                        decimal: true),
                    _NumberField(
                        key: const ValueKey('ai.node.maxOutput'),
                        controller: _maxOutput,
                        label: l.aiMaxOutput,
                        hint: l.aiNodeInherited(
                            widget.inheritedMaxOutput > 0 ? '${widget.inheritedMaxOutput}' : l.aiModelDefault)),
                    _NumberField(
                        key: const ValueKey('ai.node.topP'),
                        controller: _topP,
                        label: l.aiNodeTopP,
                        hint: l.aiNodeTopPUnset,
                        decimal: true),
                    TgTextCell(title: l.aiNodeReasoning, value: _reasoningLabel(l, _reasoning), onTap: _pickReasoning),
                  ],
                  TgHeaderCell(l.aiNetTimeouts),
                  for (final field in _Timeout.values)
                    _NumberField(
                      key: ValueKey('ai.timeout.${field.name}'),
                      controller: _timeouts[field]!,
                      label: field.label(l),
                      hint: netHint(field),
                    ),
                  if (!_isNode) TgInfoCell(l.aiNetUnlimitedHint),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(21, 4, 21, 0),
                child: Text(_error!, style: TextStyle(color: p.danger, fontSize: 13, decoration: TextDecoration.none)),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Wrap(
                alignment: WrapAlignment.end,
                children: [
                  Tap(
                    onTap: () => Navigator.of(context).pop(),
                    child: Padding(
                        padding: const EdgeInsets.all(14),
                        child:
                            Text(l.actionCancel, style: TextStyle(color: p.subtitle, decoration: TextDecoration.none))),
                  ),
                  Tap(
                    onTap: _save,
                    child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(l.actionSave,
                            style: TextStyle(
                                color: p.accent, decoration: TextDecoration.none, fontWeight: FontWeight.w600))),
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

class _NumberField extends StatelessWidget {
  const _NumberField(
      {super.key, required this.controller, required this.label, required this.hint, this.decimal = false});

  final TextEditingController controller;
  final String label;
  final String hint;
  final bool decimal;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Padding(
      padding: const EdgeInsets.fromLTRB(21, 8, 21, 8),
      child: Row(children: [
        Expanded(child: Text(label, style: TextStyle(color: p.title, fontSize: 15, decoration: TextDecoration.none))),
        const SizedBox(width: 12),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(color: p.bg, borderRadius: BorderRadius.circular(6)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Semantics(
                label: label,
                child: TgEdit(
                  controller: controller,
                  hint: hint,
                  keyboardType: TextInputType.numberWithOptions(decimal: decimal),
                  style: TextStyle(color: p.title, fontSize: 15, decoration: TextDecoration.none),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

import 'package:flutter/widgets.dart';

import '../../app_info.dart';
import '../../core/overlays.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/provider_model.dart';
import '../../l10n/x.dart';
import '../ai_model_picker.dart';
import '../ai_widgets.dart';
import '../tg_cells.dart';
import 'ai_diagnostics_page.dart';
import 'node_params_sheet.dart';

class AiAdvancedTab extends StatelessWidget {
  const AiAdvancedTab({super.key});

  @override
  Widget build(BuildContext context) {
    final cfg = AiScope.of(context);
    final s = cfg.settings;
    final l = context.l;

    return ListView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
      physics: const ClampingScrollPhysics(),
      children: [
        const SizedBox(height: 12),
        TgSection(
          header: l.aiRepliesHeader,
          footer: l.aiRepliesFooter,
          children: [
            TgTextCell(
              icon: Ic.chats,
              title: l.aiReplyStyle,
              value: s.replyMode == ReplyMode.full ? l.aiReplyStyleFull : l.aiReplyStyleCharacter,
              onTap: () => pickReplyMode(context, cfg),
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
                value: s.temperature.toStringAsFixed(2),
                onTap: () => _pickTemperature(context)),
            TgTextCell(
                icon: Ic.list,
                title: l.aiMaxOutput,
                value: s.maxOutput > 0 ? l.pluralTokens(s.maxOutput) : l.aiModelDefault,
                onTap: () => _pickMaxOutput(context)),
          ],
        ),
        TgSection(
          header: l.aiNetworkHeader,
          footer: l.aiNetworkFooter,
          children: [
            TgTextCell(
                icon: Ic.user,
                title: l.aiUserAgent,
                subtitle: s.userAgent.trim().isEmpty ? defaultUserAgent : null,
                value: s.userAgent.trim().isEmpty ? null : s.userAgent,
                onTap: () => _pickUserAgent(context)),
            TgTextCell(
                icon: Ic.list,
                title: l.aiGlobalHeaders,
                subtitle: s.globalHeaders.any((h) => h.key.trim().isNotEmpty)
                    ? [
                        for (final h in s.globalHeaders)
                          if (h.key.trim().isNotEmpty) h.key.trim()
                      ].join(', ')
                    : l.aiHeadersNone,
                onTap: () => _pickGlobalHeaders(context)),
            TgTextCell(
              icon: Ic.clock,
              title: l.aiNetTimeouts,
              onTap: () async {
                final net = await showAiTimeoutSheet(context, cfg.settings.net);
                if (net != null && context.mounted) cfg.update((settings) => settings.copyWith(net: net));
              },
            ),
            TgCheckCell(
              title: l.aiNetCooldownEnabled,
              value: s.cooldownEnabled,
              onChanged: (enabled) => cfg.update((settings) => settings.copyWith(cooldownEnabled: enabled)),
            ),
            TgCheckCell(
              title: l.aiDiagRecord,
              value: s.requestLogEnabled,
              onChanged: (enabled) => cfg.update((settings) => settings.copyWith(requestLogEnabled: enabled)),
            ),
            TgTextCell(
                icon: Ic.list,
                title: l.aiDiagTitle,
                divider: false,
                onTap: () => openAiDiagnostics(context, cfg.gateway.log)),
          ],
        ),
        _genSection(context, s),
      ],
    );
  }

  Widget _genSection(BuildContext context, AiSettings s) {
    final l = context.l;
    final imageProvider = s.imageProviderId.trim().isEmpty ? null : findProvider(s, s.imageProviderId);

    return TgSection(
      header: l.aiSettingsVoiceImage,
      footer: l.aiSettingsVoiceImageSub,
      children: [
        TgTextCell(
          icon: Ic.image,
          title: l.aiSettingsImageProvider,
          subtitle:
              imageProvider?.name ?? (s.imageProviderId.trim().isEmpty ? l.voiceImageNotConfigured : s.imageProviderId),
          value: l.personaModelChange,
          onTap: () => _pickGenProvider(context),
        ),
        TgTextCell(
          icon: Ic.ai,
          title: l.aiSettingsImageModel,
          subtitle: s.imageModelId.trim().isEmpty ? l.voiceImageNotConfigured : s.imageModelId,
          value: l.personaModelChange,
          onTap: () => _pickImageModel(context),
        ),
        TgTextCell(
          icon: Ic.image,
          title: l.aiSettingsImageSize,
          subtitle: s.imageSize,
          value: l.personaModelChange,
          divider: false,
          onTap: () => _pickGenImageSize(context),
        ),
      ],
    );
  }

  Future<void> _pickGenProvider(BuildContext context) async {
    final cfg = AiScope.read(context);
    final l = context.l;
    final picked = await showAiModelPicker(
      context,
      cfg: cfg,
      title: l.aiSettingsImageProvider,
      purpose: ModelPurpose.image,
    );
    if (picked == null) return;
    cfg.update((s) => s.copyWith(imageProviderId: picked.providerId, imageModelId: picked.modelId));
  }

  Future<void> _pickImageModel(BuildContext context) async {
    final cfg = AiScope.read(context);
    final l = context.l;
    final v = await showTgInput(
      context,
      title: l.aiSettingsImageModel,
      initial: cfg.settings.imageModelId,
      hint: 'gpt-image-1',
    );
    if (v == null) return;
    cfg.update((s) => s.copyWith(imageModelId: v.trim()));
  }

  Future<void> _pickGenImageSize(BuildContext context) async {
    final cfg = AiScope.read(context);
    final l = context.l;
    const sizes = ['1024x1024', '1536x1024', '1024x1536', '1792x1024', '1024x1792', '512x512'];
    final v = await showAiSelect<String>(
      context,
      title: l.aiSettingsImageSize,
      value: cfg.settings.imageSize,
      options: [for (final size in sizes) (value: size, label: size, sub: null)],
    );
    if (v == null) return;
    cfg.update((s) => s.copyWith(imageSize: v));
  }

  Future<void> _pickUserAgent(BuildContext context) async {
    final cfg = AiScope.read(context);
    final l = context.l;
    final v =
        await showTgInput(context, title: l.aiUserAgent, initial: cfg.settings.userAgent, hint: l.aiUserAgentHint);
    if (v == null) return;
    cfg.update((s) => s.copyWith(userAgent: v.trim()));
  }

  Future<void> _pickGlobalHeaders(BuildContext context) async {
    final cfg = AiScope.read(context);
    final l = context.l;
    final current = cfg.settings.globalHeaders;
    final text = [
      for (final h in current)
        if (h.key.trim().isNotEmpty) '${h.key.trim()}: ${h.value}'
    ].join('\n');
    final v = await showTgInput(context, title: l.aiGlobalHeaders, initial: text, hint: l.aiHeadersHint, maxLines: 4);
    if (v == null) return;
    final rows = <KeyValue>[];
    for (final line in v.split('\n')) {
      final separator = line.indexOf(':');
      if (separator <= 0) continue;
      final key = line.substring(0, separator).trim();
      if (key.isEmpty) continue;
      rows.add(KeyValue(key, line.substring(separator + 1).trim()));
    }
    cfg.update((s) => s.copyWith(globalHeaders: rows));
  }

  Future<void> _pickTemperature(BuildContext context) async {
    final cfg = AiScope.read(context);
    final l = context.l;
    final v = await showAiSelect<double>(
      context,
      title: l.aiTemperature,
      value: cfg.settings.temperature,
      options: [
        for (final t in const [0.0, 0.2, 0.4, 0.7, 1.0, 1.3])
          (
            value: t,
            label: t.toStringAsFixed(2),
            sub: t == 0
                ? l.aiTempDeterministic
                : (t <= 0.4 ? l.aiTempFocused : (t <= 1.0 ? l.aiTempBalanced : l.aiTempLoose))
          )
      ],
    );
    if (v == null) return;
    cfg.update((s) => s.copyWith(temperature: v));
  }

  Future<void> _pickMaxOutput(BuildContext context) async {
    final cfg = AiScope.read(context);
    const options = [0, 512, 1024, 2048, 4096, 8192, 16384];
    final l = context.l;
    final v = await showAiSelect<int>(
      context,
      title: l.aiMaxOutput,
      value: cfg.settings.maxOutput,
      options: [
        for (final o in options)
          (value: o, label: o == 0 ? l.aiModelDefault : l.pluralTokens(o), sub: o == 0 ? l.aiUseCatalogDefault : null)
      ],
    );
    if (v == null) return;
    cfg.update((s) => s.copyWith(maxOutput: v));
  }
}

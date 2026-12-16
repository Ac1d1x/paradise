import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/ai/schema.dart';
import '../data/image_gen_config.dart';
import '../l10n/x.dart';
import 'ai_model_picker.dart';
import 'ai_widgets.dart';
import 'tg_cells.dart';

/// Top-level standalone Image Generation settings page under Capabilities,
/// peer to SpeechPage.
void openImageGenSettings(BuildContext context) {
  Navigator.of(context).push(TgRoute(builder: (_) => const ImageGenPage()));
}

String imageGenSummary(BuildContext context, AppLocalizations l) {
  final cfg = ImageGenScope.of(context);
  if (!cfg.configured) return l.voiceImageNotConfigured;
  final ai = AiScope.of(context);
  final provider = findProvider(ai.settings, cfg.providerId);
  return '${provider?.name ?? cfg.providerId} · ${cfg.modelId}';
}

class ImageGenPage extends StatelessWidget {
  const ImageGenPage({super.key});

  static const _sizes = [
    '1024x1024',
    '1536x1024',
    '1024x1536',
    '1792x1024',
    '1024x1792',
    '512x512',
  ];

  @override
  Widget build(BuildContext context) {
    final img = ImageGenScope.of(context);
    final ai = AiScope.of(context);
    final l = context.l;
    final p = context.p;
    final provider = img.providerId.isEmpty
        ? null
        : findProvider(ai.settings, img.providerId);

    return TgSettingsPage(
      title: l.imageGenTitle,
      builder: (context, _) => ListView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 36),
        children: [
          const SizedBox(height: 12),
          TgSection(
            header: l.imageGenDefaultHeader,
            footer: l.aiSettingsVoiceImageSub,
            children: [
              TgTextCell(
                icon: Ic.image,
                title: l.aiSettingsImageProvider,
                subtitle: provider?.name ??
                    (img.providerId.isEmpty
                        ? l.voiceImageNotConfigured
                        : img.providerId),
                value: l.personaModelChange,
                onTap: () async {
                  final picked = await showAiModelPicker(
                    context,
                    cfg: ai,
                    title: l.aiSettingsImageProvider,
                    purpose: ModelPurpose.image,
                  );
                  if (picked == null) return;
                  img.setTarget(
                    providerId: picked.providerId,
                    modelId: picked.modelId,
                  );
                },
              ),
              TgTextCell(
                icon: Ic.ai,
                title: l.aiSettingsImageModel,
                subtitle: img.modelId.isEmpty
                    ? l.voiceImageNotConfigured
                    : img.modelId,
                value: l.personaModelChange,
                onTap: () async {
                  final v = await showTgInput(
                    context,
                    title: l.aiSettingsImageModel,
                    initial: img.modelId,
                    hint: 'gpt-image-1',
                  );
                  if (v != null) img.setModelId(v);
                },
              ),
              TgTextCell(
                icon: Ic.palette,
                title: l.aiSettingsImageSize,
                subtitle: img.size,
                value: l.personaModelChange,
                divider: false,
                onTap: () async {
                  final v = await showAiSelect<String>(
                    context,
                    title: l.aiSettingsImageSize,
                    value: img.size,
                    options: [
                      for (final s in _sizes) (value: s, label: s, sub: null),
                    ],
                  );
                  if (v != null) img.setSize(v);
                },
              ),
            ],
          ),
          TgExpandable(
            expanded: img.configured,
            child: TgSection(
              children: [
                TgTextCell(
                  icon: Ic.trash,
                  iconColor: p.danger,
                  title: l.imageGenClear,
                  divider: false,
                  onTap: img.clear,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

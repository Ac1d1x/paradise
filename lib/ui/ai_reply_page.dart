import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/ui_kit.dart';
import '../data/ai/schema.dart';
import '../data/store.dart';
import '../l10n/x.dart';
import 'ai_model_picker.dart';
import 'ai_widgets.dart';
import 'compaction_page.dart';
import 'tg_cells.dart';

void openAiReplySettings(BuildContext c) =>
    Navigator.of(c).push(TgRoute(builder: (_) => const AiReplyPage()));

class AiReplyPage extends StatefulWidget {
  const AiReplyPage({super.key});

  @override
  State<AiReplyPage> createState() => _AiReplyPageState();
}

class _AiReplyPageState extends State<AiReplyPage> {
  var _advanced = false;

  @override
  Widget build(BuildContext context) {
    final st = context.store;
    final ai = AiScope.of(context);
    final l = context.l;
    final cp = st.compaction;
    final provider =
        cp.providerId.isEmpty ? null : findProvider(ai.settings, cp.providerId);
    final model = cp.providerId.isEmpty || cp.modelId.isEmpty
        ? l.aiCompactionFollowActive
        : '${provider?.name ?? cp.providerId} · ${cp.modelId}';

    return TgSettingsPage(
      title: l.aiCompactionHeader,
      builder: (c, _) => ListView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const SizedBox(height: 12),
          TgSection(
            footer: l.aiCompactionAutoFooter,
            children: [
              TgCheckCell(
                title: l.aiCompactionToggle,
                value: cp.enabled,
                onChanged: (value) =>
                    st.setCompaction(cp.copyWith(enabled: value)),
              ),
              TgCheckCell(
                icon: Ic.clock,
                title: l.aiCompactionDaily,
                subtitle: l.aiCompactionDailySub,
                value: cp.dailyEnabled,
                divider: cp.dailyEnabled,
                onChanged: (value) =>
                    st.setCompaction(cp.copyWith(dailyEnabled: value)),
              ),
              if (cp.enabled)
                TgTextCell(
                  icon: Ic.ai,
                  title: l.aiSummaryModel,
                  subtitle: model,
                  divider: false,
                  onTap: () async {
                    final picked = await showAiModelPicker(
                      context,
                      cfg: ai,
                      title: l.aiSummaryModelPickerTitle,
                      allowFollowChain: true,
                      current: PickedModel(
                        providerId: cp.providerId,
                        modelId: cp.modelId,
                      ),
                      followTitle: l.aiCompactionFollowActive,
                      followSubtitle: l.aiCompactionFollowActiveSub,
                    );
                    if (picked != null) {
                      st.setCompaction(cp.copyWith(
                        providerId: picked.providerId,
                        modelId: picked.modelId,
                      ));
                    }
                  },
                ),
            ],
          ),
          if (cp.enabled) ...[
            TgSection(children: [
              TgTextCell(
                icon: Ic.gear,
                title: l.aiCompactionAdvanced,
                subtitle: l.aiCompactionAdvancedSub,
                value: _advanced ? l.profileOn : null,
                divider: _advanced,
                onTap: () => setState(() => _advanced = !_advanced),
              ),
              TgExpandable.list(
                expanded: _advanced,
                children: [
                  TgTextCell(
                    icon: Ic.up,
                    title: l.aiCompactionThreshold,
                    value: '${(cp.triggerRatio * 100).round()}%',
                    onTap: () async {
                      final value = await showAiSelect<int>(
                        context,
                        title: l.aiCompactionThreshold,
                        value: (cp.triggerRatio * 100).round(),
                        options: [
                          for (final percent in const [
                            10,
                            20,
                            30,
                            40,
                            50,
                            60,
                            70,
                            80,
                            90
                          ])
                            (value: percent, label: '$percent%', sub: null),
                        ],
                      );
                      if (value != null) {
                        st.setCompaction(
                            cp.copyWith(triggerRatio: value / 100));
                      }
                    },
                  ),
                  TgTextCell(
                    icon: Ic.textSize,
                    title: l.aiSummaryLength,
                    value: l.pluralChars(cp.targetChars),
                    onTap: () async {
                      final value = await showAiSelect<int>(
                        context,
                        title: l.aiSummaryLength,
                        value: cp.targetChars,
                        options: [
                          for (final count in const [600, 1200, 2000, 3200])
                            (
                              value: count,
                              label: l.pluralChars(count),
                              sub: null
                            ),
                        ],
                      );
                      if (value != null) {
                        st.setCompaction(cp.copyWith(targetChars: value));
                      }
                    },
                  ),
                  TgTextCell(
                    icon: Ic.ai,
                    title: l.aiNodeReasoning,
                    value: cp.reasoning.name,
                    onTap: () async {
                      final value = await showAiSelect<ReasoningEffort>(
                        context,
                        title: l.aiNodeReasoning,
                        value: cp.reasoning,
                        options: [
                          for (final effort in ReasoningEffort.values)
                            (value: effort, label: effort.name, sub: null),
                        ],
                      );
                      if (value != null) {
                        st.setCompaction(cp.copyWith(reasoning: value));
                      }
                    },
                  ),
                  TgTextCell(
                    icon: Ic.check,
                    title: l.aiCompactTestTitle,
                    divider: false,
                    onTap: () => openCompactionTest(context),
                  ),
                ],
              ),
            ]),
          ],
        ],
      ),
    );
  }
}

String aiReplySummary(Store st) {
  final l = L10n.current;
  return st.compaction.enabled ? l.profileOn : l.profileOff;
}

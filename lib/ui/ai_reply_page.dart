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

/// Settings > Dialogue & Reply:
/// Process details, tool-loop budget, Markdown, history images, and context compaction.
class AiReplyPage extends StatelessWidget {
  const AiReplyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final st = context.store;
    final ai = AiScope.of(context);
    final l = context.l;
    final cp = st.compaction;
    final sumProvider = cp.providerId.isEmpty
        ? null
        : findProvider(ai.settings, cp.providerId);
    final sumLabel = (cp.providerId.isEmpty || cp.modelId.isEmpty)
        ? l.aiCompactionFollowActive
        : '${sumProvider?.name ?? cp.providerId} · ${cp.modelId}';

    return TgSettingsPage(
      title: l.aiReplyTitle,
      builder: (c, _) => ListView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const SizedBox(height: 12),
          TgSection(
            header: l.processDetailsHeader,
            footer: l.processDetailsFooter,
            children: [
              TgCheckCell(
                icon: Ic.list,
                title: l.processDetailsTitle,
                subtitle: l.processDetailsSub,
                value: st.showProcessDetails,
                divider: st.showProcessDetails,
                onChanged: st.setShowProcessDetails,
              ),
              if (st.showProcessDetails) ...[
                TgCheckCell(
                  icon: Ic.ai,
                  title: l.processThinking,
                  subtitle: l.processThinkingSub,
                  value: st.showThinking,
                  onChanged: st.setShowThinking,
                ),
                TgCheckCell(
                  icon: Ic.gear,
                  title: l.processToolCalls,
                  subtitle: l.processToolCallsSub,
                  value: st.showToolCalls,
                  divider: false,
                  onChanged: st.setShowToolCalls,
                ),
              ],
            ],
          ),
          TgSection(
            header: l.replyExecutionHeader,
            footer: l.replyExecutionFooter,
            children: [
              TgTextCell(
                icon: Ic.regen,
                title: l.replyMaxPass,
                subtitle: l.replyMaxPassSub,
                value: st.agentMaxPass <= 0
                    ? l.aiReplyAgentPassUnlimited
                    : l.aiReplyAgentPassRounds(st.agentMaxPass),
                onTap: () => _pickAgentMaxPass(context, st),
              ),
              TgCheckCell(
                icon: Ic.palette,
                title: l.aiReplyMarkdown,
                subtitle: l.aiReplyMarkdownSub,
                value: !st.stripMarkdownInCharacterMode,
                divider: false,
                onChanged: (v) => st.setStripMarkdownInCharacterMode(!v),
              ),
            ],
          ),
          TgSection(
            header: l.aiHistoryImagesHeader,
            footer: l.aiHistoryImagesFooter,
            children: [
              TgTextCell(
                icon: Ic.image,
                title: l.aiHistoryImages,
                value: st.historyImages == 0
                    ? l.aiHistoryImagesOff
                    : l.pluralImages(st.historyImages),
                divider: false,
                onTap: () => _pickHistoryImages(context, st),
              ),
            ],
          ),
          TgSection(
            header: l.aiCompactionHeader,
            footer: l.aiCompactionAutoFooter,
            children: [
              TgCheckCell(
                icon: Ic.list,
                title: l.aiCompactionToggle,
                value: cp.enabled,
                divider: true,
                onChanged: (v) => st.setCompaction(cp.copyWith(enabled: v)),
              ),
              TgCheckCell(
                icon: Ic.clock,
                title: l.aiCompactionDaily,
                subtitle: l.aiCompactionDailySub,
                value: cp.dailyEnabled,
                divider: cp.enabled || cp.dailyEnabled,
                onChanged: (v) => st.setCompaction(cp.copyWith(dailyEnabled: v)),
              ),
              TgExpandable.list(
                expanded: cp.enabled || cp.dailyEnabled,
                children: [
                  TgTextCell(
                    icon: Ic.ai,
                    title: l.aiSummaryModel,
                    subtitle: sumLabel,
                    onTap: () async {
                      final picked = await showAiModelPicker(
                        context,
                        cfg: ai,
                        title: l.aiSummaryModelPickerTitle,
                        allowFollowChain: true,
                        followTitle: l.aiCompactionFollowActive,
                        followSubtitle: l.aiCompactionFollowActiveSub,
                      );
                      if (picked == null) return;
                      st.setCompaction(cp.copyWith(
                        providerId: picked.providerId,
                        modelId: picked.modelId,
                      ));
                    },
                  ),
                  TgTextCell(
                    icon: Ic.ai,
                    title: l.aiNodeReasoning,
                    value: cp.reasoning.name,
                    onTap: () async {
                      final v = await showAiSelect<ReasoningEffort>(
                        context,
                        title: l.aiNodeReasoning,
                        value: cp.reasoning,
                        options: [
                          for (final r in ReasoningEffort.values)
                            (value: r, label: r.name, sub: null),
                        ],
                      );
                      if (v != null) {
                        st.setCompaction(cp.copyWith(reasoning: v));
                      }
                    },
                  ),
                  if (cp.enabled)
                    TgTextCell(
                      icon: Ic.up,
                      title: l.aiCompactionThreshold,
                      value: '${(cp.triggerRatio * 100).round()}%',
                      onTap: () async {
                        final currentPct = (cp.triggerRatio * 100).round();
                        final v = await showAiSelect<int>(
                          context,
                          title: l.aiCompactionThreshold,
                          value: currentPct,
                          options: [
                            for (final pct in const [10, 20, 30, 40, 50, 60, 70, 80, 90])
                              (value: pct, label: '$pct%', sub: null),
                          ],
                        );
                        if (v != null) {
                          st.setCompaction(cp.copyWith(triggerRatio: v / 100));
                        }
                      },
                    ),
                  TgTextCell(
                    icon: Ic.textSize,
                    title: l.aiSummaryLength,
                    value: l.pluralChars(cp.targetChars),
                    onTap: () async {
                      final v = await showAiSelect<int>(
                        context,
                        title: l.aiSummaryLength,
                        value: cp.targetChars,
                        options: [
                          for (final n in const [600, 1200, 2000, 3200])
                            (value: n, label: l.pluralChars(n), sub: null),
                        ],
                      );
                      if (v != null) {
                        st.setCompaction(cp.copyWith(targetChars: v));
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
            ],
          ),
          TgInfoCell(l.aiReplyPersonaFooter),
        ],
      ),
    );
  }

  Future<void> _pickAgentMaxPass(BuildContext context, Store st) async {
    final l = context.l;
    const steps = [2, 4, 8, 16, 32, 64];
    final v = await showAiSelect<int>(
      context,
      title: l.replyMaxPass,
      value: st.agentMaxPass,
      options: [
        for (final n in steps)
          (value: n, label: l.aiReplyAgentPassRounds(n), sub: null),
        (
          value: 0,
          label: l.aiReplyAgentPassUnlimited,
          sub: l.aiReplyAgentPassUnlimitedSub,
        ),
      ],
    );
    if (v == null || v == st.agentMaxPass) return;
    st.setAgentMaxPass(v);
  }

  Future<void> _pickHistoryImages(BuildContext context, Store st) async {
    final l = context.l;
    final v = await showAiSelect<int>(
      context,
      title: l.aiHistoryImagesTitle,
      value: st.historyImages,
      options: [
        for (final n in const [0, 1, 3, 6, 12])
          (
            value: n,
            label: n == 0 ? l.aiHistoryImagesOff : l.pluralImages(n),
            sub: n == 0 ? l.aiHistoryImagesOffSub : null,
          ),
      ],
    );
    if (v != null) st.setHistoryImages(v);
  }
}

String aiReplySummary(Store st) {
  final l = L10n.current;
  if (!st.showProcessDetails) return l.aiReplySummaryNone;
  final on = [
    if (st.showThinking) l.aiReplySummaryThinking,
    if (st.showToolCalls) l.aiReplySummaryTools,
  ];
  return on.isEmpty ? l.aiReplySummaryNone : on.join(' · ');
}

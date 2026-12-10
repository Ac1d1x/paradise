import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/ui_kit.dart';
import '../data/store.dart';
import '../l10n/x.dart';
import 'ai_model_picker.dart' show AiScope;
import 'ai_widgets.dart';
import 'tg_cells.dart';

// Settings > Dialogue and process details. Tool availability belongs to the
// five peer capability modules; this page only decides what the user sees of
// the work and how much of a tool loop one reply may run.

void openAiReplySettings(BuildContext c) =>
    Navigator.of(c).push(TgRoute(builder: (_) => const AiReplyPage()));

class AiReplyPage extends StatelessWidget {
  const AiReplyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final st = context.store;
    final ai = AiScope.of(context);
    final l = context.l;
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
                value: !ai.settings.stripMarkdownInCharacterMode,
                divider: false,
                onChanged: (v) => ai.update(
                    (x) => x.copyWith(stripMarkdownInCharacterMode: !v)),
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
          sub: l.aiReplyAgentPassUnlimitedSub
        ),
      ],
    );
    if (v == null || v == st.agentMaxPass) return;
    st.setAgentMaxPass(v);
  }
}

/// One line for the settings entry row, naming what process details shows.
String aiReplySummary(Store st) {
  final l = L10n.current;
  if (!st.showProcessDetails) return l.aiReplySummaryNone;
  final on = [
    if (st.showThinking) l.aiReplySummaryThinking,
    if (st.showToolCalls) l.aiReplySummaryTools,
  ];
  return on.isEmpty ? l.aiReplySummaryNone : on.join(' · ');
}

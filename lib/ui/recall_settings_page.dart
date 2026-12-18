import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../data/ai/schema.dart' show findProvider;
import '../l10n/x.dart';
import 'ai_widgets.dart';
import 'ai_model_picker.dart';
import 'memory_page.dart';
import 'tg_cells.dart';

String recallSettingsSummary(Store store, AppLocalizations l) {
  final settings = store.recallSettings;
  if (!settings.enabled) return l.profileOff;
  return 'BM25 · Top-${settings.topK} · ${settings.budgetChars}';
}

class MemoryAccessCell extends StatelessWidget {
  const MemoryAccessCell(
      {super.key,
      required this.title,
      required this.value,
      required this.onChanged});

  final String title;
  final MemoryAccess value;
  final ValueChanged<MemoryAccess> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    String label(MemoryAccess mode) => switch (mode) {
          MemoryAccess.full => l.personaMemoryFull,
          MemoryAccess.readGlobal => l.personaMemoryReadGlobal,
          MemoryAccess.isolated => l.personaMemoryIsolated,
          MemoryAccess.off => l.personaMemoryOff,
        };
    return TgTextCell(
      title: title,
      value: label(value),
      divider: false,
      onTap: () async {
        final picked = await showAiSelect<MemoryAccess>(
          context,
          title: title,
          value: value,
          options: [
            for (final mode in MemoryAccess.values)
              (value: mode, label: label(mode), sub: null)
          ],
        );
        if (context.mounted && picked != null) onChanged(picked);
      },
    );
  }
}

class RecallSettingsPage extends StatelessWidget {
  const RecallSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = Store.of(context);
    final settings = store.recallSettings;
    final l = context.l;
    const capacities = [25, 50, 100, 150, 200, 300, 500, 750, 1000];
    final compaction = store.compaction;
    final ai = AiScope.read(context);
    final summaryProvider = compaction.providerId.isEmpty
        ? null
        : findProvider(ai.settings, compaction.providerId);
    final summaryLabel =
        compaction.providerId.isEmpty || compaction.modelId.isEmpty
            ? l.aiCompactionFollowActive
            : '${summaryProvider?.name ?? compaction.providerId} · ${compaction.modelId}';

    Widget number<T extends num>(
        String title, T value, List<T> levels, ValueChanged<T> change,
        {String? hint, String suffix = '', bool last = false}) {
      String label(T v) => '$v$suffix';
      return TgTextCell(
        title: title,
        subtitle: hint,
        value: label(value),
        divider: !last,
        onTap: () async {
          final picked = await showAiSelect<T>(
            context,
            title: title,
            value: value,
            options: [
              for (final level in levels)
                (value: level, label: label(level), sub: null)
            ],
          );
          if (context.mounted && picked != null) change(picked);
        },
      );
    }

    return TgSettingsPage(
      title: l.recallTitle,
      builder: (context, _) => ListView(
        padding:
            EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
        children: [
          TgSection(children: [
            TgCheckCell(
                title: l.recallEnabled,
                subtitle: l.recallEnabledHint,
                value: settings.enabled,
                onChanged: (value) =>
                    store.setRecallSettings(settings.copyWith(enabled: value))),
            TgTextCell(
                title: l.recallManage,
                value: '${store.recallStore?.atomCount ?? 0}',
                onTap: () => Navigator.of(context)
                    .push(TgRoute(builder: (_) => const MemoryPage()))),
            MemoryAccessCell(
                title: l.recallDefaultAccess,
                value: settings.defaultAccess,
                onChanged: (value) => store.setRecallSettings(
                    store.recallSettings.copyWith(defaultAccess: value))),
          ]),
          TgExpandable.list(expanded: settings.enabled, children: [
            TgSection(header: l.recallEngineGroup, children: [
              TgTextCell(
                  title: l.recallBackend, subtitle: 'BM25 · CJK Bi-gram'),
              number(
                  l.recallTopK,
                  settings.topK,
                  const [1, 2, 3, 4, 5, 6, 7, 8],
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(topK: v)),
                  hint: l.recallTopKHint),
              number(
                  l.recallBudget,
                  settings.budgetChars,
                  [for (var n = 400; n <= 4000; n += 200) n],
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(budgetChars: v)),
                  hint: l.recallBudgetHint),
              number<double>(
                  l.recallMinScore,
                  settings.minScore,
                  const [0, 0.25, 0.5, 1, 1.5, 2, 3, 4, 6, 8],
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(minScore: v)),
                  hint: l.recallMinScoreHint),
              number<double>(
                  l.recallBoost,
                  settings.triggerBoost,
                  const [1, 1.5, 2, 2.5, 3, 4, 5, 8, 10],
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(triggerBoost: v)),
                  hint: l.recallBoostHint,
                  suffix: '×'),
              number(
                  l.recallQuery,
                  settings.minQueryChars,
                  const [0, 1, 2, 3, 4, 5, 6, 8, 10, 15, 20],
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(minQueryChars: v)),
                  hint: l.recallQueryHint,
                  last: true),
            ]),
            TgSection(header: l.recallPolicy, children: [
              TgTextCell(
                title: l.aiSummaryModel,
                subtitle: '$summaryLabel · ${l.memoryDistillSharedModelHint}',
                onTap: () async {
                  final picked = await showAiModelPicker(
                    context,
                    cfg: ai,
                    title: l.aiSummaryModelPickerTitle,
                    allowFollowChain: true,
                    current: PickedModel(
                      providerId: compaction.providerId,
                      modelId: compaction.modelId,
                    ),
                    followTitle: l.aiCompactionFollowActive,
                    followSubtitle: l.aiCompactionFollowActiveSub,
                  );
                  if (context.mounted && picked != null) {
                    store.setCompaction(compaction.copyWith(
                      providerId: picked.providerId,
                      modelId: picked.modelId,
                    ));
                  }
                },
              ),
              TgCheckCell(
                  title: l.recallLore,
                  subtitle: l.recallLoreHint,
                  value: settings.absorbWorldLore,
                  onChanged: (v) => store.setRecallSettings(
                      settings.copyWith(absorbWorldLore: v))),
              TgCheckCell(
                  title: l.recallAuto,
                  subtitle: l.recallAutoHint,
                  value: settings.autoDistillOnCompact,
                  onChanged: (v) => store.setRecallSettings(
                      settings.copyWith(autoDistillOnCompact: v))),
              number(
                  l.recallBatch,
                  settings.distillBatchLimit,
                  const [20, 30, 40, 50, 60, 70, 80],
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(distillBatchLimit: v)),
                  hint: l.recallBatchHint),
              number(
                  l.recallRoleCap,
                  settings.roleAtomCap,
                  capacities,
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(roleAtomCap: v))),
              number(
                  l.recallGlobalCap,
                  settings.globalAtomCap,
                  capacities,
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(globalAtomCap: v)),
                  last: true),
            ]),
          ]),
        ],
      ),
    );
  }
}

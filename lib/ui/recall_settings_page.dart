import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

import '../core/overlays.dart';
import '../data/models.dart';
import '../data/recall/embedding/embedder.dart';
import '../data/recall/recall_benchmark.dart';
import '../data/recall/recall_settings.dart' show RecallRetrievalMode;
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
  final mode = settings.hybridEnabled ? l.recallHybridOn : l.recallHybridOff;
  return '$mode · Top-${settings.topK} · ${settings.budgetChars}';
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
    const bigCapacities = [...capacities, 2000, 5000, 10000];
    const topicCapacities = [20, 50, 100, 150, 200, 300, 500];
    const idleMinutes = [1, 2, 5, 8, 12, 20, 30, 45, 60];
    final compaction = store.compaction;
    final ai = AiScope.read(context);
    final summaryProvider = compaction.providerId.isEmpty
        ? null
        : findProvider(ai.settings, compaction.providerId);
    final summaryLabel = compaction.providerId.isEmpty ||
            compaction.modelId.isEmpty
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
            TgCheckCell(
              title: l.memoryMonologueHeader,
              subtitle: l.memoryMonologueFooter,
              value: settings.innerMonologueEnabled,
              divider: false,
              onChanged: (value) => store.setRecallSettings(
                  store.recallSettings.copyWith(innerMonologueEnabled: value)),
            ),
          ]),
          TgExpandable.list(expanded: settings.enabled, children: [
            TgSection(header: l.recallGroupRetrieval, children: [
              TgTextCell(
                  title: l.recallBackend,
                  subtitle: settings.hybridEnabled
                      ? l.recallBackendHybrid
                      : l.recallBackendLexical),
              TgCheckCell(
                title: l.recallHybridMode,
                subtitle: settings.hybridEnabled
                    ? l.recallHybridOn
                    : l.recallHybridOff,
                value: settings.hybridEnabled,
                onChanged: (enabled) => store.setRecallSettings(
                    store.recallSettings.copyWith(
                        retrievalMode: enabled
                            ? RecallRetrievalMode.hybrid
                            : RecallRetrievalMode.lexical)),
              ),
              if (settings.hybridEnabled) ...[
                number<double>(
                  l.recallMinCosine,
                  settings.minCosine,
                  const [0.55, 0.60, 0.65, 0.70, 0.75, 0.80, 0.85],
                  (value) => store.setRecallSettings(
                      store.recallSettings.copyWith(minCosine: value)),
                ),
                number<double>(
                  l.recallVectorWeight,
                  settings.vectorWeight,
                  const [0.2, 0.3, 0.4, 0.5, 0.6],
                  (value) => store.setRecallSettings(
                      store.recallSettings.copyWith(vectorWeight: value)),
                ),
              ],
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
                  [for (var n = 400; n <= 6000; n += 200) n],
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
            TgSection(
              header: l.recallGroupIndex,
              children: [const RecallModelDiagnostics()],
            ),
            TgSection(header: l.recallGroupDistillation, children: [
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
                  bigCapacities,
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(roleAtomCap: v))),
              number(
                  l.recallGlobalCap,
                  settings.globalAtomCap,
                  bigCapacities,
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(globalAtomCap: v))),
              number(
                  l.recallTopicCap,
                  settings.topicAtomCap,
                  topicCapacities,
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(topicAtomCap: v)),
                  hint: l.recallTopicCapHint),
              number(
                  l.recallIdleUnload,
                  settings.idleUnloadMinutes,
                  idleMinutes,
                  (v) => store.setRecallSettings(
                      store.recallSettings.copyWith(idleUnloadMinutes: v)),
                  hint: l.recallIdleUnloadHint,
                  last: true),
            ]),
          ]),
        ],
      ),
    );
  }
}

class RecallModelDiagnostics extends StatefulWidget {
  const RecallModelDiagnostics({super.key});

  @override
  State<RecallModelDiagnostics> createState() => _RecallModelDiagnosticsState();
}

class _RecallModelDiagnosticsState extends State<RecallModelDiagnostics> {
  String? _status;
  bool _busy = false;
  bool _available = false;
  bool _benchBusy = false;
  String? _benchStatus;

  ValueNotifier<int>? _progress;
  Object? _coverageKey;

  void _indexChanged() {
    if (mounted) setState(() => _refresh(Store.read(context)));
  }

  @override
  void dispose() {
    _progress?.removeListener(_indexChanged);
    super.dispose();
  }

  Future<({int indexed, int eligible})>? _coverage;

  @override
  void initState() {
    super.initState();
    RecallModelInstaller.isBundled.then((available) {
      if (mounted) setState(() => _available = available);
    }).catchError((_) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = Store.of(context);
    final progress = store.recallCoordinator.vectorProgress;
    if (_progress != progress) {
      _progress?.removeListener(_indexChanged);
      _progress = progress..addListener(_indexChanged);
    }
    _refresh(store);
  }

  void _refresh(Store store) {
    if (!store.recallSettings.hybridEnabled) {
      _coverageKey = null;
      _coverage = null;
      return;
    }
    final recall = store.recallCoordinator.store;
    final vectors = store.recallCoordinator.persistence.recallVectors;
    final key = (vectors, recall?.atomRevision, _progress?.value, RecallEmbeddingRuntime.generation);
    if (_coverageKey == key) return;
    _coverageKey = key;
    _coverage = recall == null || vectors == null
        ? null
        : vectors
            .coverage(
              atoms: recall.allAtoms,
              modelTag: RecallEmbeddingRuntime.modelTag,
              dimension: 512,
            )
            .catchError((_) => (indexed: 0, eligible: 0));
  }

  Future<void> _runBenchmark() async {
    setState(() => _busy = true);
    try {
      final load = await RecallEmbeddingRuntime.loadBundled();
      final samples = <int>[];
      List<double> vector = const [];
      for (var i = 0; i < 20; i++) {
        final started = DateTime.now();
        vector =
            await RecallEmbeddingRuntime.embed('我更喜欢无糖豆浆，也会使用 Android 手机。');
        samples.add(DateTime.now().difference(started).inMilliseconds);
      }
      samples.sort();
      final p50 = samples[(samples.length * .50).floor()];
      final p95 =
          samples[(samples.length * .95).floor().clamp(0, samples.length - 1)];
      final norm = vector.fold<double>(0, (sum, value) => sum + value * value);
      setState(() => _status =
          'load ${load.inMilliseconds} ms · hot P50 $p50 ms · P95 $p95 ms · dim ${vector.length} · norm ${norm.toStringAsFixed(4)}');
    } on PlatformException catch (error) {
      setState(() => _status = error.message ?? error.code);
    } catch (error) {
      setState(() => _status = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unload() async {
    setState(() => _busy = true);
    try {
      await RecallEmbeddingRuntime.removeBundled();
      setState(() => _status = 'Model unloaded and removed');
    } catch (error) {
      setState(() => _status = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rebuild() async {
    setState(() => _busy = true);
    try {
      await Store.of(context).recallCoordinator.rebuildVectorIndex();
      if (mounted) setState(() => _status = 'Vector index rebuilt');
    } catch (error) {
      if (mounted) setState(() => _status = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Full isolated 5000-card benchmark. Runs entirely on a throwaway SQLite
  /// file; every metric also goes out as [RECALL_BENCH] debugPrint lines so
  /// `adb logcat -s flutter` on a Release build captures the whole dataset.
  Future<void> _runBench5000() async {
    setState(() {
      _benchBusy = true;
      _benchStatus = null;
    });
    try {
      final report = await RecallBenchmark.run5000();
      if (mounted) setState(() => _benchStatus = report.formatSummary());
    } catch (error) {
      if (mounted) setState(() => _benchStatus = error.toString());
    } finally {
      if (mounted) setState(() => _benchBusy = false);
    }
  }

  String _lastSearchLabel(Store store) {
    final micros = store
            .recallCoordinator.persistence.recallVectors?.lastSearchMicros ??
        0;
    return micros <= 0 ? '—' : '${(micros / 1000).toStringAsFixed(2)} ms';
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return const SizedBox.shrink();
    final l = context.l;
    final store = Store.of(context);
    final hybridEnabled = store.recallSettings.hybridEnabled;
    return Column(children: [
      TgTextCell(
        title: l.recallVectorModel,
        subtitle: _status ?? l.recallVectorIdle,
        divider: true,
      ),
      if (hybridEnabled) ...[
        FutureBuilder<({int indexed, int eligible})>(
          future: _coverage,
          builder: (context, snapshot) => TgTextCell(
            title: snapshot.hasData
                ? l.recallVectorCoverage(
                    snapshot.data!.indexed, snapshot.data!.eligible)
                : l.recallVectorCoverage(0, 0),
            subtitle: snapshot.hasError ? snapshot.error.toString() : null,
            divider: true,
          ),
        ),
        TgTextCell(
          title: l.recallVectorRebuild,
          divider: true,
          onTap: _busy ? null : _rebuild,
        ),
        TgTextCell(
          title: l.recallResidentIndex,
          value: '${store.recallCoordinator.persistence.recallVectors?.residentIndexSize ?? 0}',
          divider: true,
        ),
        TgTextCell(
          title: l.recallLastSearch,
          value: _lastSearchLabel(store),
          divider: true,
        ),
      ],
      TgTextCell(
        title: l.recallVectorRun,
        subtitle: _status ?? l.recallVectorIdle,
        divider: true,
        onTap: _busy ? null : _runBenchmark,
      ),
      TgTextCell(
        title: _benchBusy ? l.recallBenchRunning : l.recallBench5000,
        subtitle: _benchStatus,
        divider: true,
        onTap: _benchBusy ? null : _runBench5000,
      ),
      TgTextCell(
        title: l.recallVectorUnload,
        divider: false,
        onTap: _busy ? null : _unload,
      ),
    ]);
  }
}

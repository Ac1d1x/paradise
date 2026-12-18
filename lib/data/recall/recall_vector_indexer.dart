import 'dart:async';

import 'recall_store.dart';
import 'recall_vector_store.dart';

class RecallVectorIndexer {
  RecallVectorIndexer({
    required this.recall,
    required this.vectors,
    required this.enabled,
    required this.modelTag,
    required this.modelGeneration,
    required this.ensureModel,
    required this.embed,
    required this.nowMs,
    required this.onChanged,
  });

  final RecallStore recall;
  final RecallVectorStore vectors;
  final bool Function() enabled;
  final String Function() modelTag;
  final int Function() modelGeneration;
  final Future<void> Function() ensureModel;
  final Future<List<double>> Function(String) embed;
  final int Function() nowMs;
  final void Function() onChanged;
  Future<void> _tail = Future.value();

  Future<void> schedule({bool rebuild = false}) {
    final job = _tail.then((_) => _index(rebuild: rebuild));
    _tail = job.then<void>((_) {}, onError: (Object _) {});
    return job;
  }

  Future<void> _index({required bool rebuild}) async {
    if (!enabled()) return;
    await ensureModel();
    if (!enabled()) return;
    final tag = modelTag();
    final generation = modelGeneration();
    if (rebuild) await vectors.clearModel(tag);
    final indexed = await vectors.loadValid(modelTag: tag, dimension: 512);
    final indexedIds = indexed.map((row) => row.atomId).toSet();
    for (final atom in recall.allAtoms) {
      if (!enabled() || modelGeneration() != generation) return;
      if (atom.alwaysOn ||
          atom.text.trim().isEmpty ||
          indexedIds.contains(atom.id)) {
        continue;
      }
      final vector = await embed(atom.text);
      final saved = await vectors.save(
        atom: atom,
        modelTag: tag,
        vector: vector,
        nowMs: nowMs(),
        generationIsCurrent: () =>
            enabled() && modelTag() == tag && modelGeneration() == generation,
      );
      if (saved) onChanged();
    }
  }
}

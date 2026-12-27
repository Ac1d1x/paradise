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
    required this.embedBatch,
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
  final Future<List<List<double>>?> Function(List<String> texts) embedBatch;
  final int Function() nowMs;
  final void Function() onChanged;
  Future<void> _tail = Future.value();

  bool _scheduled = false;
  bool _rebuild = false;
  bool _stopped = false;

  Future<void> schedule({bool rebuild = false}) {
    if (_stopped) return _tail;
    _rebuild |= rebuild;
    if (_scheduled) return _tail;
    _scheduled = true;
    final job = _tail.then((_) async {
      _scheduled = false;
      final clear = _rebuild;
      _rebuild = false;
      await _index(rebuild: clear);
    });
    _tail = job.then<void>((_) {}, onError: (Object _) {});
    return job;
  }

  Future<void> stopAndDrain() {
    _stopped = true;
    return _tail;
  }

  Future<void> _index({required bool rebuild}) async {
    if (_stopped || !enabled()) return;
    final tag = modelTag();
    if (rebuild) await vectors.clearModel(tag);
    final indexed = await vectors.indexedIds(tag, 512);
    final pending = recall.allAtoms
        .where((atom) =>
            !atom.alwaysOn &&
            atom.text.trim().isNotEmpty &&
            !indexed.contains(atom.id))
        .toList();
    if (_stopped || !enabled() || pending.isEmpty) return;
    await ensureModel();
    final generation = modelGeneration();
    bool current() =>
        !_stopped &&
        enabled() &&
        modelGeneration() == generation &&
        modelTag() == tag;
    for (var start = 0; start < pending.length; start += 8) {
      final batch = <VectorInput>[];
      final chunk = pending.skip(start).take(8).toList();
      // Batch the whole chunk in one FFI round trip; fall back to per-atom
      // embeds when the batch call is unavailable or fails.
      List<List<double>?>? vectorsForChunk;
      if (current()) {
        try {
          final batchVectors =
              await embedBatch(chunk.map((atom) => atom.text).toList());
          vectorsForChunk =
              batchVectors?.map<List<double>?>((vector) => vector).toList();
        } catch (_) {
          vectorsForChunk = null;
        }
      }
      for (var i = 0; i < chunk.length; i++) {
        if (!current()) return;
        List<double>? vector = vectorsForChunk?[i];
        if (vector != null && vector.length != 512) vector = null;
        if (vector == null) {
          try {
            vector = await embed(chunk[i].text);
          } catch (_) {
            // A single bad sample must not block following atoms.
            continue;
          }
        }
        if (vector.length == 512) batch.add((atom: chunk[i], vector: vector));
      }
      if (!current()) return;
      if (batch.isNotEmpty &&
          await vectors.saveBatch(batch,
                  modelTag: tag, nowMs: nowMs(), generationIsCurrent: current) >
              0) {
        onChanged();
      }
      await Future<void>.delayed(Duration.zero);
    }
  }
}

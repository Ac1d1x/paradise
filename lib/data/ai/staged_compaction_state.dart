import 'conversation_compaction.dart';

/// Per-conversation in-memory staged summaries and their invalidation epochs.
class StagedCompactionState {
  final Map<String, StagedCompaction> jobs = {};
  final Map<String, int> _generations = {};

  int generationOf(String chatId) => _generations[chatId] ?? 0;

  void invalidate(String chatId) {
    _generations[chatId] = generationOf(chatId) + 1;
    jobs.remove(chatId)?.cancel.cancel();
  }

  void invalidateAll() {
    for (final id in {...jobs.keys, ..._generations.keys}) {
      invalidate(id);
    }
  }

  Future<void> shutdown() async {
    final pending = jobs.values.toList();
    invalidateAll();
    await Future.wait(pending.map((stage) => stage.future.then<void>(
          (_) {},
          onError: (Object _) {},
        )));
  }
}

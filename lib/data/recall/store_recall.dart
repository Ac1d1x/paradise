import '../ai/errors.dart' show AiCancel;
import '../models.dart';
import '../store.dart';
import 'memory_gardener.dart';
import 'recall_models.dart';
import 'recall_distill_result.dart';
import 'recall_settings.dart';
import 'recall_store.dart';
import 'embedding/embedder.dart';

extension StoreRecall on Store {
  RecallSettings get recallSettings => recallCoordinator.settings.recall;
  void setRecallSettings(RecallSettings value) {
    final previous = recallSettings;
    recallCoordinator.settings.setRecall(value);
    RecallEmbeddingRuntime.configureIdleUnloadMinutes(value.idleUnloadMinutes);
    recallCoordinator.settingsChanged(previous);
  }

  RecallStore? get recallStore => recallCoordinator.store;
  MemoryGardener get memoryGardener => recallCoordinator.gardener;
  void checkpointCommitted(Chat chat) =>
      recallCoordinator.checkpointCommitted(chat);
  Future<bool> distillRecall(Chat chat,
          {bool manual = false, AiCancel? cancel}) =>
      recallCoordinator.distill(chat, manual: manual, cancel: cancel);
  Future<RecallDistillResult> distillRecallResult(Chat chat,
          {bool manual = false, AiCancel? cancel}) =>
      recallCoordinator.distillResult(chat, manual: manual, cancel: cancel);
  Future<void> saveRecallAtom(RecallAtom atom) =>
      recallCoordinator.saveAtom(atom);
  Future<void> deleteRecallAtom(RecallAtom atom) =>
      recallCoordinator.deleteAtom(atom);
  Future<void> saveRecallProfile(RecallProfile profile) =>
      recallCoordinator.saveProfile(profile);

  /// Manual whole-warehouse curation for a chat's oversized topic warehouses.
  Future<List<String>> curateRecallTopics(Chat chat) =>
      recallCoordinator.curateTopics(chat);

  /// Manual sorting of the ungrouped buffer into new or existing topics.
  Future<bool> curateUngroupedRecallAtoms(Chat chat) =>
      recallCoordinator.curateUngroupedAtoms(chat);
}

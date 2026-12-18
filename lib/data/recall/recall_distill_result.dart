import '../ai/errors.dart';

enum RecallDistillStatus {
  updated,
  processed,
  nothingNew,
  disabled,
  noModel,
  busy,
  cancelled,
  conflict,
  failed,
}

class RecallDistillResult {
  const RecallDistillResult(
    this.status, {
    this.processedMessages = 0,
    this.changedAtoms = 0,
    this.hasMore = false,
    this.error,
  });

  final RecallDistillStatus status;
  final int processedMessages;
  final int changedAtoms;
  final bool hasMore;
  final AiError? error;

  bool get changed => status == RecallDistillStatus.updated;
}

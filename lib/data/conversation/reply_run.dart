import '../ai/errors.dart';
import '../models.dart';

class ConversationRun {
  final AiCancel token = AiCancel();
  Msg? toolRow;
  void Function()? onInterrupt;

  bool get cancelled => token.cancelled;
}

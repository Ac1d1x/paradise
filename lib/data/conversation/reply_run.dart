import '../ai/errors.dart';
import '../models.dart';

class ConversationRun {
  final AiCancel token = AiCancel();
  Msg? toolRow;
  void Function()? onInterrupt;

  /// True while the shared loop is between/inside tool work, where a new user
  /// message can turn the current run instead of cancelling it.
  bool steerable = false;

  /// New user instructions collected while [steerable]. The loop drains one
  /// per batch boundary and injects it as a fresh user turn.
  final List<String> steeringQueue = [];

  bool get cancelled => token.cancelled;
}

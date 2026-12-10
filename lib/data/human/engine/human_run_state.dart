import '../../conversation/reply_run.dart';
import '../../models.dart';
import '../human_models.dart';

/// Per-generation scratch shared by the human reply sink and its tools.
///
/// It lives on the engine side so both presentation and tool families can see
/// the same bubble queue and quote target without the engine importing tools.
class HumanRunState {
  HumanRunState({
    required this.chat,
    required this.run,
    required this.rng,
    required this.proactive,
    required this.flush,
  });

  final Chat chat;
  final ConversationRun run;
  final HumanRandom rng;
  final bool proactive;

  /// resolves when every queued bubble of this run has been shown
  final Future<void> Function() flush;

  String? quote;
  int textSent = 0;
  int toolMsgs = 0;
  int nextAt = 0;
}

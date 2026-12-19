import 'dart:async';

import '../ai/errors.dart';
import '../models.dart';

enum ReplyOutcome { delivered, silent, failed, cancelled, busy }

class ConversationRun {
  final accepted = <String>{};
  final queued = <String>{};
  bool redirected = false;
  int deliveredCards = 0;
  void Function()? finish;

  String? takeSteering() {
    if (steeringQueue.isEmpty) return null;
    final text = steeringQueue.join('\n');
    steeringQueue.clear();
    accepted.addAll(queued);
    queued.clear();
    redirected = true;
    return text;
  }

  void settle(Chat chat, {required bool success}) {
    for (final msg in chat.msgs) {
      if (!msg.out || msg.state != St.sending) continue;
      if (accepted.contains(msg.id)) {
        msg.state = success ? St.read : St.failed;
      } else if (queued.contains(msg.id)) {
        msg.state = St.failed;
      }
    }
  }

  final AiCancel token = AiCancel();
  final _rowKey = Object();
  Msg? get toolRow => Zone.current[_rowKey] as Msg?;
  Future<T> withToolRow<T>(Msg? row, Future<T> Function() invoke) =>
      runZoned(invoke, zoneValues: {_rowKey: row});

  final pacingWaiters = <void Function()>{};
  bool get interrupted => cancelled || steeringQueue.isNotEmpty;
  void steer(String text) {
    steeringQueue.add(text);
    for (final wake in pacingWaiters.toList()) {
      wake();
    }
  }

  void Function()? onInterrupt;

  /// True while the shared loop is between/inside tool work, where a new user
  /// message can turn the current run instead of cancelling it.
  bool steerable = false;

  /// New user instructions collected while [steerable]. The loop drains one
  /// per batch boundary and injects it as a fresh user turn.
  final List<String> steeringQueue = [];

  bool get cancelled => token.cancelled;
}

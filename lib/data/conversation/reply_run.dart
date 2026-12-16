import 'dart:async';

import '../ai/errors.dart';
import '../models.dart';

class ConversationRun {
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

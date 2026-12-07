import 'package:flutter/foundation.dart';

import 'errors.dart';

enum HealthState { unknown, ok, cooling, keyInvalid, quota }

class TargetStatus {
  const TargetStatus({this.state = HealthState.unknown, this.lastError, this.lastTtftMs, this.lastOkAt, this.coolingLeft});

  final HealthState state;
  final AiError? lastError;
  final int? lastTtftMs;
  final DateTime? lastOkAt;
  final Duration? coolingLeft;
}

class HealthBook extends ChangeNotifier {
  HealthBook({DateTime Function()? now});

  Duration? keyCooling(String providerId, String keyId) => throw UnimplementedError();
  Duration? targetCooling(String providerId, String modelId) => throw UnimplementedError();
  TargetStatus statusOf(String providerId, String modelId) => throw UnimplementedError();
  TargetStatus keyStatusOf(String providerId, String keyId) => throw UnimplementedError();

  void onSuccess({required String providerId, required String keyId, required String modelId, required int ttftMs}) => throw UnimplementedError();

  void onFailure({required String providerId, required String keyId, required String modelId, required AiError error}) => throw UnimplementedError();

  void reset({String? providerId, String? keyId}) {}
}

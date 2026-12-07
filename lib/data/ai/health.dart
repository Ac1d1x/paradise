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
  HealthBook({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final _keys = <(String, String), _HealthEntry>{};
  final _targets = <(String, String), _HealthEntry>{};
  final _nextKey = <String, int>{};

  Duration? keyCooling(String providerId, String keyId) => _keys[(providerId, keyId)]?.remaining(_now());
  Duration? targetCooling(String providerId, String modelId) => _targets[(providerId, modelId)]?.remaining(_now());
  TargetStatus statusOf(String providerId, String modelId) => _targets[(providerId, modelId)]?.status(_now()) ?? const TargetStatus();
  TargetStatus keyStatusOf(String providerId, String keyId) => _keys[(providerId, keyId)]?.status(_now()) ?? const TargetStatus();

  bool canTryKey(String providerId, String keyId) {
    final entry = _keys[(providerId, keyId)];
    return entry?.probing != true && entry?.remaining(_now()) == null;
  }

  int nextKeyStart(String providerId, int count) {
    if (count < 2) return 0;
    final start = (_nextKey[providerId] ?? 0) % count;
    _nextKey[providerId] = start + 1;
    return start;
  }

  HealthAttempt? tryStartAttempt({required String providerId, required String keyId, required String modelId}) {
    final now = _now();
    final key = _keys[(providerId, keyId)];
    final target = _targets[(providerId, modelId)];
    if (key?.probing == true || key?.remaining(now) != null || target?.probing == true) return null;
    return HealthAttempt._(target?.isHalfOpen(now) == true ? target : null, key?.isHalfOpen(now) == true ? key : null);
  }

  void onSuccess({required String providerId, required String keyId, required String modelId, required int ttftMs}) {
    final now = _now();
    _keys.putIfAbsent((providerId, keyId), _HealthEntry.new).succeed(now, ttftMs);
    _targets.putIfAbsent((providerId, modelId), _HealthEntry.new).succeed(now, ttftMs);
    notifyListeners();
  }

  void onFailure({required String providerId, required String keyId, required String modelId, required AiError error}) {
    if (error.kind.affectsKeyHealth) {
      final entry = _keys.putIfAbsent((providerId, keyId), _HealthEntry.new);
      entry.fail(_now(), error, sameKindOnly: true);
      entry.cooldown = switch (error.kind) {
        AiErrorKind.auth => const Duration(minutes: 30),
        AiErrorKind.quota => _escalate(900, entry.failures - 1, 7200),
        _ => error.retryAfter ?? _escalate(20, entry.failures - 1, 300),
      };
    } else if (error.kind.affectsTargetHealth) {
      final entry = _targets.putIfAbsent((providerId, modelId), _HealthEntry.new);
      entry.fail(_now(), error);
      if (entry.failures >= 2) entry.cooldown = _escalate(20, entry.failures - 2, 300);
    } else {
      return;
    }
    notifyListeners();
  }

  void reset({String? providerId, String? keyId}) {
    final size = _keys.length + _targets.length;
    _keys.removeWhere((id, _) => (providerId == null || id.$1 == providerId) && (keyId == null || id.$2 == keyId));
    if (keyId == null) {
      _targets.removeWhere((id, _) => providerId == null || id.$1 == providerId);
      if (providerId == null) {
        _nextKey.clear();
      } else {
        _nextKey.remove(providerId);
      }
    }
    if (size != _keys.length + _targets.length) notifyListeners();
  }
}

extension AiHealthEffect on AiErrorKind {
  bool get affectsKeyHealth => this == AiErrorKind.auth || this == AiErrorKind.quota || this == AiErrorKind.rate;

  bool get affectsTargetHealth => this == AiErrorKind.server || this == AiErrorKind.network || this == AiErrorKind.timeout || this == AiErrorKind.empty;
}

class HealthAttempt {
  HealthAttempt._(this._target, this._key) {
    _target?.probing = true;
    _key?.probing = true;
  }

  final _HealthEntry? _target;
  final _HealthEntry? _key;

  bool get targetProbe => _target != null;
  bool get keyProbe => _key != null;

  void release() {
    _target?.probing = false;
    _key?.probing = false;
  }
}

Duration _escalate(int baseSeconds, int steps, int maxSeconds) =>
    Duration(seconds: (baseSeconds << steps.clamp(0, 10)).clamp(baseSeconds, maxSeconds));

class _HealthEntry {
  bool probing = false;
  int failures = 0;
  Duration? cooldown;
  DateTime? _failedAt;
  AiError? _lastError;
  DateTime? _lastOkAt;
  int? _lastTtftMs;

  void succeed(DateTime now, int ttftMs) {
    failures = 0;
    cooldown = null;
    _failedAt = null;
    _lastError = null;
    _lastOkAt = now;
    _lastTtftMs = ttftMs;
  }

  void fail(DateTime now, AiError error, {bool sameKindOnly = false}) {
    failures = sameKindOnly && _lastError?.kind != error.kind ? 1 : failures + 1;
    _failedAt = now;
    _lastError = error.redacted(const []);
  }

  Duration? remaining(DateTime now) {
    final duration = cooldown;
    final start = _failedAt;
    if (duration == null || start == null) return null;
    final elapsed = now.difference(start);
    if (elapsed >= duration) return null;
    return elapsed.isNegative ? duration : duration - elapsed;
  }

  bool isHalfOpen(DateTime now) => cooldown != null && remaining(now) == null;

  TargetStatus status(DateTime now) {
    final left = remaining(now);
    final state = left == null
        ? (_lastError == null && _lastOkAt != null ? HealthState.ok : HealthState.unknown)
        : switch (_lastError?.kind) {
            AiErrorKind.auth => HealthState.keyInvalid,
            AiErrorKind.quota => HealthState.quota,
            _ => HealthState.cooling,
          };
    return TargetStatus(state: state, lastError: _lastError, lastOkAt: _lastOkAt, lastTtftMs: _lastTtftMs, coolingLeft: left);
  }
}

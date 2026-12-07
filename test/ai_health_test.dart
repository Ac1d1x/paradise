import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/health.dart';

void main() {
  late DateTime now;
  late HealthBook health;

  setUp(() {
    now = DateTime.utc(2026, 12, 8);
    health = HealthBook(now: () => now);
  });
  tearDown(() => health.dispose());

  void advance(Duration elapsed) => now = now.add(elapsed);
  void failWith(AiErrorKind kind, {String provider = 'provider', String key = 'key', String model = 'model', Duration? retryAfter}) {
    health.onFailure(providerId: provider, keyId: key, modelId: model, error: AiError(kind, 'failure', 0, retryAfter));
  }

  test('auth cools only that key for 30 minutes, and a key edit clears it', () {
    failWith(AiErrorKind.auth);
    expect(health.keyStatusOf('provider', 'key').state, HealthState.keyInvalid);
    expect(health.keyCooling('provider', 'key'), const Duration(minutes: 30));
    expect(health.keyStatusOf('provider', 'other').state, HealthState.unknown);
    expect(health.statusOf('provider', 'model').lastError, isNull);
    advance(const Duration(minutes: 20));
    expect(health.keyCooling('provider', 'key'), const Duration(minutes: 10));
    health.reset(providerId: 'provider', keyId: 'key');
    expect(health.keyCooling('provider', 'key'), isNull);
    expect(health.keyStatusOf('provider', 'key').state, HealthState.unknown);
  });

  test('consecutive quota failures double from 15 minutes to the two hour cap', () {
    for (final minutes in [15, 30, 60, 120, 120]) {
      failWith(AiErrorKind.quota);
      final status = health.keyStatusOf('provider', 'key');
      expect(status.state, HealthState.quota);
      expect(status.coolingLeft, Duration(minutes: minutes));
      advance(status.coolingLeft!);
      expect(health.keyCooling('provider', 'key'), isNull);
    }
    failWith(AiErrorKind.rate);
    failWith(AiErrorKind.quota);
    expect(health.keyCooling('provider', 'key'), const Duration(minutes: 15));
  });

  test('rate honors Retry-After and otherwise escalates to five minutes', () {
    failWith(AiErrorKind.rate, key: 'explicit', retryAfter: const Duration(milliseconds: 725));
    expect(health.keyCooling('provider', 'explicit'), const Duration(milliseconds: 725));
    expect(health.keyStatusOf('provider', 'explicit').state, HealthState.cooling);
    for (final seconds in [20, 40, 80, 160, 300, 300]) {
      failWith(AiErrorKind.rate);
      final wait = Duration(seconds: seconds);
      expect(health.keyCooling('provider', 'key'), wait);
      advance(wait);
    }
    expect(health.targetCooling('provider', 'model'), isNull);
  });

  test('two target failures trigger cooling, with a five minute cap', () {
    failWith(AiErrorKind.server);
    expect(health.targetCooling('provider', 'model'), isNull);
    expect(health.statusOf('provider', 'model').lastError?.kind, AiErrorKind.server);
    const errors = [AiErrorKind.network, AiErrorKind.timeout, AiErrorKind.empty, AiErrorKind.server, AiErrorKind.network, AiErrorKind.empty];
    const seconds = [20, 40, 80, 160, 300, 300];
    for (var index = 0; index < errors.length; index++) {
      failWith(errors[index], key: 'another-key');
      final status = health.statusOf('provider', 'model');
      expect(status.state, HealthState.cooling);
      expect(status.lastError?.kind, errors[index]);
      expect(status.coolingLeft, Duration(seconds: seconds[index]));
      advance(status.coolingLeft!);
    }
    expect(health.keyStatusOf('provider', 'key').lastError, isNull);
    expect(health.statusOf('provider', 'other-model').lastError, isNull);
  });

  test('half-open compares the clock; only one probe can run and failure doubles', () {
    failWith(AiErrorKind.server);
    failWith(AiErrorKind.server);
    HealthAttempt? start({String key = 'key'}) => health.tryStartAttempt(providerId: 'provider', keyId: key, modelId: 'model');
    advance(const Duration(milliseconds: 19999));
    final fallback = start()!;
    expect(fallback.targetProbe, isFalse);
    fallback.release();
    advance(const Duration(milliseconds: 1));
    final probe = start()!;
    expect(probe.targetProbe, isTrue);
    expect(start(key: 'other-key'), isNull);
    failWith(AiErrorKind.network);
    probe.release();
    expect(health.targetCooling('provider', 'model'), const Duration(seconds: 40));

    advance(const Duration(seconds: 40));
    final recovered = start()!;
    expect(recovered.targetProbe, isTrue);
    health.onSuccess(providerId: 'provider', keyId: 'key', modelId: 'model', ttftMs: 124);
    recovered.release();
    for (final status in [health.statusOf('provider', 'model'), health.keyStatusOf('provider', 'key')]) {
      expect(status.state, HealthState.ok);
      expect(status.lastTtftMs, 124);
      expect(status.lastOkAt, now);
      expect(status.coolingLeft, isNull);
      expect(status.lastError, isNull);
    }
    failWith(AiErrorKind.timeout);
    expect(health.targetCooling('provider', 'model'), isNull);
  });

  test('an expired key reserves one probe across models', () {
    failWith(AiErrorKind.rate);
    expect(health.tryStartAttempt(providerId: 'provider', keyId: 'key', modelId: 'model'), isNull);
    advance(const Duration(seconds: 20));
    final probe = health.tryStartAttempt(providerId: 'provider', keyId: 'key', modelId: 'model')!;
    expect(probe.keyProbe, isTrue);
    expect(health.tryStartAttempt(providerId: 'provider', keyId: 'key', modelId: 'another'), isNull);
    probe.release();
    final next = health.tryStartAttempt(providerId: 'provider', keyId: 'key', modelId: 'another')!;
    next.release();
  });

  test('non-health errors do not change status, metrics, streaks, or listeners', () {
    health.onSuccess(providerId: 'provider', keyId: 'key', modelId: 'model', ttftMs: 42);
    final recordedAt = now;
    failWith(AiErrorKind.network);
    var notifications = 0;
    health.addListener(() => notifications++);
    advance(const Duration(seconds: 1));
    for (final ignored in [AiErrorKind.badRequest, AiErrorKind.notFound, AiErrorKind.contextOverflow, AiErrorKind.aborted, AiErrorKind.unknown]) {
      failWith(ignored);
    }
    expect(notifications, 0);
    expect(health.statusOf('provider', 'model').lastError?.kind, AiErrorKind.network);
    expect(health.statusOf('provider', 'model').lastOkAt, recordedAt);
    expect(health.keyStatusOf('provider', 'key').lastTtftMs, 42);
    failWith(AiErrorKind.server);
    expect(notifications, 1);
    expect(health.targetCooling('provider', 'model'), const Duration(seconds: 20));
  });

  test('provider and global reset remove only the intended entries', () {
    failWith(AiErrorKind.quota);
    failWith(AiErrorKind.auth, provider: 'backup');
    failWith(AiErrorKind.server);
    failWith(AiErrorKind.server);
    health.reset(providerId: 'provider', keyId: 'key');
    expect(health.keyCooling('provider', 'key'), isNull);
    expect(health.targetCooling('provider', 'model'), isNotNull);
    health.reset(providerId: 'provider');
    expect(health.targetCooling('provider', 'model'), isNull);
    expect(health.keyCooling('backup', 'key'), isNotNull);
    health.reset();
    expect(health.keyCooling('backup', 'key'), isNull);
  });
}

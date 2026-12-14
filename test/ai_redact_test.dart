import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/request_log.dart';

void main() {
  test('obscures embedded credentials in messages, labels and exports', () {
    const secret = 'private value+123';
    const detail =
        'https://example.test/stream?key=from-url&ok=1\nBearer from-auth\nx-api-key: from-header\nx-goog-api-key: from-google';
    final log = RequestLog(secrets: () => [secret]);
    addTearDown(log.dispose);
    log.add(RequestLogEntry(
      at: DateTime(2026),
      kind: 'chat',
      providerName: secret,
      model: 'model',
      keyLabel: Uri.encodeComponent(secret),
      protocol: 'openai-chat',
      outcome: 'error',
      message: '$detail $secret',
    ));
    for (final value in [
      'from-url',
      'from-auth',
      'from-header',
      'from-google',
      secret,
      Uri.encodeComponent(secret)
    ]) {
      expect(log.entries.single.message, isNot(contains(value)));
      expect(log.export(), isNot(contains(value)));
    }
    expect(log.export(), contains('ok=1'));
    expect(redactSecrets('{"x-api-key":"quoted secret"}', []),
        isNot(contains('quoted secret')));
    final sanitized = redactSecrets('Bearer $secret, x-api-key: known', [secret]);
    expect(sanitized, 'Bearer [redacted], x-api-key: [redacted]');
    expect(redactSecrets(sanitized, [secret]), sanitized);
    expect(redactSecrets('?key=unknown', ['k']), '?key=[redacted]');
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/adapters.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/router.dart';
import 'package:paradise/data/ai/sse.dart';

const _key = ResolvedKey(id: 'test', label: 'Test', secret: 'private-token_123');

Future<AiError> _httpFailure(Map<String, String> headers) async {
  final client = MockClient((_) async => http.Response('Bearer ${_key.secret}', 429, headers: headers));
  try {
    final live = await postJson('https://fixture.invalid/v1', headers: {}, body: {}, client: client, secrets: [_key.secret]);
    live.close();
    fail('expected an HTTP error');
  } on AiError catch (error) {
    return error;
  }
}

void main() {
  const kinds = {
    400: AiErrorKind.badRequest,
    401: AiErrorKind.auth,
    402: AiErrorKind.quota,
    403: AiErrorKind.auth,
    404: AiErrorKind.notFound,
    405: AiErrorKind.notFound,
    408: AiErrorKind.timeout,
    410: AiErrorKind.notFound,
    413: AiErrorKind.contextOverflow,
    422: AiErrorKind.notFound,
    429: AiErrorKind.rate,
    451: AiErrorKind.unknown,
    500: AiErrorKind.server,
    503: AiErrorKind.server,
    529: AiErrorKind.server,
  };
  for (final entry in kinds.entries) {
    test('HTTP ${entry.key} classifies as ${entry.value.name}', () {
      final error = classify(entry.key, 'gateway said no');
      expect(error.kind, entry.value);
      expect(error.status, entry.key);
    });
  }

  test('400 can still signal quota or context overflow', () {
    expect(classify(400, '{"error":"maximum context length"}').kind, AiErrorKind.contextOverflow);
    expect(classify(400, '{"error":{"message":"insufficient credits"}}').kind, AiErrorKind.quota);
    expect(classify(400, 'authentication failed').kind, AiErrorKind.badRequest);
  });

  test('only a statusless unknown may be retried, and timeouts are distinct', () {
    expect(classify(418, 'unknown').retryable, isFalse);
    expect(classify(502, 'unknown').retryable, isTrue);
    expect(classify(404, '').retryable, isFalse);
    expect(toAiError(StateError('unexpected')).retryable, isTrue);
    final timeout = toAiError(TimeoutException('deadline'));
    expect(timeout.kind, AiErrorKind.timeout);
    expect(timeout.retryable, isTrue);
  });

  test('HTML pages are diagnosed without including markup or its contents', () {
    for (final body in [' \r\n<!DOCTYPE html><title>private page</title>', '<HTML lang="en">private page</HTML>']) {
      final error = classify(502, body).redacted(const []);
      expect(error.kind, AiErrorKind.server);
      expect(error.isHtml, isTrue);
      expect(error.message, 'The gateway returned an HTML page (HTTP 502)');
    }
  });

  test('SSE classification accepts strings, numeric codes, and protocol error types', () {
    expect(streamErrorOf({}), isNull);
    expect(streamErrorOf({'error': null}), isNull);
    expect(streamErrorOf({'error': 'maximum context length was exceeded'})?.kind, AiErrorKind.contextOverflow);
    expect(streamErrorOf({'error': 'insufficient_quota'})?.kind, AiErrorKind.quota);
    expect(streamErrorOf({'error': {'code': '404', 'message': 'no such model'}})?.kind, AiErrorKind.notFound);
    expect(streamErrorOf({'error': {'type': 'authentication_error', 'message': 'Access denied'}})?.kind, AiErrorKind.auth);
    expect(streamErrorOf({'error': {'status': 'RESOURCE_EXHAUSTED'}})?.kind, AiErrorKind.rate);
  });

  test('postJson reads Retry-After seconds and preserves it during redaction', () async {
    final error = await _httpFailure({'Retry-After': '3'});
    expect(error.kind, AiErrorKind.rate);
    expect(error.status, 429);
    expect(error.retryAfter, const Duration(seconds: 3));
    expect(error.message, 'Bearer [redacted]');
    final copy = AiError(error.kind, 'token ${_key.secret}', error.status, error.retryAfter).redacted([_key.secret]);
    expect((copy.kind, copy.status, copy.retryAfter), (error.kind, error.status, error.retryAfter));
    expect(copy.message, 'token [redacted]');
  });

  test('postJson uses milliseconds before seconds and falls back for invalid headers', () async {
    final error = await _httpFailure({'Retry-After-Ms': '125', 'retry-after': '3'});
    expect(error.retryAfter, const Duration(milliseconds: 125));
    expect((await _httpFailure({'retry-after-ms': '-1', 'retry-after': '2'})).retryAfter, const Duration(seconds: 2));
    expect((await _httpFailure({'retry-after-ms': 'NaN', 'retry-after': 'nonsense'})).retryAfter, isNull);
  });

  test('postJson accepts an HTTP date and clamps expired dates to zero', () async {
    final now = DateTime.now().toUtc();
    final deadline = HttpDate.format(now.add(const Duration(seconds: 20)));
    final error = await _httpFailure({'retry-after': deadline});
    expect(error.retryAfter!.inMilliseconds, inInclusiveRange(16000, 20000));
    final expired = await _httpFailure({'retry-after': HttpDate.format(now.subtract(const Duration(seconds: 1)))});
    expect(expired.retryAfter, Duration.zero);
  });

  for (final kind in ProviderKind.values) {
    test('${kind.name} surfaces top-level SSE errors on HTTP 200', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType('text', 'event-stream');
        final event = jsonEncode({'error': {'code': 429, 'message': 'try again for ${_key.secret}'}});
        request.response.write('data: $event\n\n');
        await request.response.close();
      });
      final provider = Provider.defaults(id: 'test', name: 'Test', kind: kind, baseUrl: 'http://127.0.0.1:${server.port}/v1');
      final request = StreamRequest(provider: provider, key: _key, model: 'm', system: '', messages: const [], temperature: 1, maxOutput: 0);
      await expectLater(adapterFor(kind).stream(request), emitsError(isA<AiError>()
        .having((error) => error.status, 'status', 429)
        .having((error) => error.kind, 'kind', AiErrorKind.rate)
        .having((error) => error.message, 'message', 'try again for [redacted]')));
    });
  }
}

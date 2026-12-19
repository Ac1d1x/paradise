import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/transport.dart';

void main() {
  LiveResponse response(Stream<List<int>> stream) => LiveResponse(http.StreamedResponse(stream, 200));

  test('SSE retains split UTF-8, comments, CRLF and multi-line data until DONE', () async {
    final bytes = utf8.encode(': ping\r\nevent: text\r\ndata: 你好\r\ndata: 😀\r\n\r\ndata: [DONE]\n\ndata: ignored\n\n');
    final events = await readSse(response(Stream.fromIterable(bytes.map((b) => [b])))).toList();
    expect(events.single.event, 'text');
    expect(events.single.data, '你好\n😀');
  });

  test('SSE delivers final data without a blank line', () async {
    final events = await readSse(response(Stream.value(utf8.encode('data: A\n\ndata: B')))).toList();
    expect(events.map((e) => e.data), ['A','B']);
  });

  test('SSE pause and resume propagate, cancellation closes only its response', () async {
    final source = StreamController<List<int>>();
    final sub = readSse(response(source.stream)).listen((_) {});
    sub.pause();
    expect(source.isPaused, isTrue);
    sub.resume();
    await Future<void>.delayed(Duration.zero);
    expect(source.isPaused, isFalse);
    await sub.cancel();
    expect(source.hasListener, isFalse);
    await source.close();
  });

  test('SSE times out while awaiting first data', () async {
    final source = StreamController<List<int>>();
    await expectLater(readSse(response(source.stream), firstEvent: const Duration(milliseconds: 10)).toList(),
        throwsA(isA<AiError>().having((e) => e.kind, 'kind', AiErrorKind.timeout)));
    await source.close();
  });
}

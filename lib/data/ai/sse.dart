import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'errors.dart';

class SseEvent {
  const SseEvent(this.data, this.event);
  final String data;
  final String event;
}

// a live request the caller owns, closing it releases the socket
class Live {
  Live(this.client, this.response);
  final http.Client client;
  final http.StreamedResponse response;
  var _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    client.close();
  }
}

final _splitRe = RegExp(r'\r?\n\r?\n');

SseEvent parseEvent(String raw) {
  final data = <String>[];
  var event = '';
  for (final line in const LineSplitter().convert(raw)) {
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'event':
        event = value;
      case 'data':
        data.add(value);
    }
  }
  return SseEvent(data.join('\n'), event);
}

// streams server sent events off a live response
// events are separated by a blank line so the tail is buffered until it closes
Stream<SseEvent> readSse(Live live, {AiCancel? cancel}) async* {
  // the loop can only check the token between chunks, and a server that has
  // gone quiet (a long think, a relay buffering the whole answer) sends none,
  // so a stop also closes the socket: the await for below wakes on the dead
  // connection instead of sitting there until the model deigns to speak
  try {
    if (cancel?.cancelled ?? false) throw AiError(AiErrorKind.aborted, 'Stopped', 0);
    cancel?.addListener(live.close);
    var buffer = '';
    await for (final chunk in live.response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (true) {
        if (cancel?.cancelled ?? false) throw AiError(AiErrorKind.aborted, 'Stopped', 0);
        final m = _splitRe.firstMatch(buffer);
        if (m == null) break;
        final raw = buffer.substring(0, m.start);
        buffer = buffer.substring(m.end);
        final event = parseEvent(raw);
        if (event.data.isNotEmpty && event.data.trim() != '[DONE]') yield event;
      }
    }
    if (cancel?.cancelled ?? false) throw AiError(AiErrorKind.aborted, 'Stopped', 0);
    final tail = parseEvent(buffer);
    if (tail.data.isNotEmpty && tail.data.trim() != '[DONE]') yield tail;
  } on AiError {
    rethrow;
  } catch (e) {
    // the close above lands here as a socket error; a stop is not a network
    // failure, the chain must not retry it and the row must not blame the wire
    if (cancel?.cancelled ?? false) throw AiError(AiErrorKind.aborted, 'Stopped', 0);
    throw toAiError(e);
  } finally {
    cancel?.removeListener(live.close);
    live.close();
  }
}

Future<Live> postJson(String url, {required Map<String, String> headers, required Object body, Duration timeout = const Duration(seconds: 45), AiCancel? cancel, http.Client? client}) async {
  final conn = client ?? http.Client();
  final aborted = Completer<Never>();
  // A client can fail synchronously before the race is listening.
  aborted.future.ignore();
  void onAbort() => aborted.completeError(AiError(AiErrorKind.aborted, 'Stopped', 0));
  Future<Result> untilAbort<Result>(Future<Result> pending) =>
      cancel == null ? pending : Future.any<Result>([pending, aborted.future]);

  var handedOff = false;
  try {
    final request = http.Request('POST', Uri.parse(url))
      ..headers.addAll({'Content-Type': 'application/json', ...headers})
      ..body = jsonEncode(body);
    if (cancel?.cancelled ?? false) throw AiError(AiErrorKind.aborted, 'Stopped', 0);
    cancel?.addListener(onAbort);
    final response = await untilAbort(conn.send(request).timeout(timeout));
    if (cancel?.cancelled ?? false) throw AiError(AiErrorKind.aborted, 'Stopped', 0);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      handedOff = true;
      return Live(conn, response);
    }
    throw classify(response.statusCode, await untilAbort(_safeText(response)));
  } catch (cause) {
    if (cancel?.cancelled ?? false) throw AiError(AiErrorKind.aborted, 'Stopped', 0);
    if (cause is AiError) rethrow;
    throw toAiError(cause);
  } finally {
    cancel?.removeListener(onAbort);
    if (!handedOff) conn.close();
  }
}

Future<Object?> getJson(String url, {required Map<String, String> headers, Duration timeout = const Duration(seconds: 10)}) async {
  final client = http.Client();
  try {
    final res = await client.get(Uri.parse(url), headers: headers).timeout(timeout);
    final text = _decode(res.bodyBytes);
    if (res.statusCode < 200 || res.statusCode >= 300) throw classify(res.statusCode, text);
    try {
      return jsonDecode(text);
    } catch (_) {
      throw AiError(AiErrorKind.server, 'The model list response was not valid JSON', res.statusCode);
    }
  } on AiError {
    rethrow;
  } catch (e) {
    throw toAiError(e);
  } finally {
    client.close();
  }
}

Future<String> _safeText(http.StreamedResponse res) async {
  try {
    return (await res.stream.bytesToString()).trim();
  } catch (_) {
    return '';
  }
}

String _decode(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } catch (_) {
    return '';
  }
}

Map<String, dynamic>? safeParse(String text) {
  try {
    final value = jsonDecode(text);
    return value is Map<String, dynamic> ? value : null;
  } catch (_) {
    return null;
  }
}

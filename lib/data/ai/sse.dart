import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:http/http.dart' as http;

import 'errors.dart';

class SseEvent {
  const SseEvent(this.data, this.event);
  final String data;
  final String event;
}

// a live request the caller owns, closing it releases the socket
class Live {
  Live(this.client, this.response, {Iterable<String> secrets = const []}) : _secrets = secrets;
  final http.Client client;
  final http.StreamedResponse response;
  final Iterable<String> _secrets;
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

const _stopped = AiError(AiErrorKind.aborted, 'Stopped');

Stream<SseEvent> readSse(
  Live live, {
  Duration firstEvent = const Duration(seconds: 45),
  Duration idle = const Duration(seconds: 60),
  Duration total = Duration.zero,
  AiCancel? cancel,
}) {
  late final StreamController<SseEvent> events;
  late final void Function() onAbort;
  StreamSubscription<String>? body;
  Timer? activityTimer;
  Timer? totalTimer;
  var finished = false;
  var receivedEvent = false;
  var buffer = '';

  void finish([AiError? error, bool consumerCancelled = false]) {
    if (finished) return;
    finished = true;
    activityTimer?.cancel();
    totalTimer?.cancel();
    cancel?.removeListener(onAbort);
    live.close();
    body?.cancel().ignore();
    if (!consumerCancelled) {
      final failure = cancel?.cancelled == true ? _stopped : error;
      if (failure != null) events.addError(failure);
    }
    events.close();
  }

  void armActivityTimer() {
    activityTimer?.cancel();
    final wait = receivedEvent ? idle : firstEvent;
    if (finished || events.isPaused || wait <= Duration.zero) return;
    activityTimer = Timer(wait, () {
      finish(AiError(AiErrorKind.timeout, receivedEvent ? 'SSE idle timeout' : 'SSE first event timeout'));
    });
  }

  void handleEvent(String raw) {
    final event = parseEvent(raw);
    if (event.data.trim() == '[DONE]') {
      finish();
    } else if (event.data.isNotEmpty) {
      receivedEvent = true;
      armActivityTimer();
      events.add(event);
    }
  }

  onAbort = () => finish(_stopped);
  events = StreamController<SseEvent>(
    onListen: () {
      cancel?.addListener(onAbort);
      if (finished) return;
      armActivityTimer();
      if (total > Duration.zero) {
        totalTimer = Timer(total, () => finish(const AiError(AiErrorKind.timeout, 'SSE total timeout')));
      }
      body = live.response.stream.transform(utf8.decoder).listen(
        (chunk) {
          buffer += chunk;
          while (!finished) {
            final separator = _splitRe.firstMatch(buffer);
            if (separator == null) break;
            final raw = buffer.substring(0, separator.start);
            buffer = buffer.substring(separator.end);
            handleEvent(raw);
          }
        },
        onError: (Object cause) => finish(toAiError(cause).redacted(live._secrets)),
        onDone: () {
          if (!finished) handleEvent(buffer);
          finish();
        },
      );
    },
    onPause: () {
      activityTimer?.cancel();
      body?.pause();
    },
    onResume: () {
      armActivityTimer();
      body?.resume();
    },
    onCancel: () => finish(null, true),
  );
  return events.stream;
}

Future<Result> _untilAbort<Result>(AiCancel? cancel, Future<Result> Function() send) async {
  if (cancel == null) return send();
  if (cancel.cancelled) throw _stopped;
  final aborted = Completer<Never>();
  aborted.future.ignore();
  void onAbort() => aborted.completeError(_stopped);
  cancel.addListener(onAbort);
  try {
    final result = await Future.any<Result>([send(), aborted.future]);
    if (cancel.cancelled) throw _stopped;
    return result;
  } finally {
    cancel.removeListener(onAbort);
  }
}

Future<Live> postJson(
  String url, {
  required Map<String, String> headers,
  required Object body,
  Duration timeout = const Duration(seconds: 45),
  AiCancel? cancel,
  Iterable<String> secrets = const [],
  http.Client? client,
}) async {
  final conn = client ?? http.Client();
  var handedOff = false;
  try {
    if (cancel?.cancelled == true) throw _stopped;
    final request = http.Request('POST', Uri.parse(url))
      ..headers.addAll({'Content-Type': 'application/json', ...headers})
      ..body = jsonEncode(body);
    final response = await _untilAbort(cancel, () => conn.send(request).timeout(timeout));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      handedOff = true;
      return Live(conn, response, secrets: secrets);
    }
    final text = await _untilAbort(cancel, () => _safeText(response).timeout(timeout, onTimeout: () => ''));
    throw classify(response.statusCode, text, retryAfter: _retryAfter(response.headers), secrets: secrets);
  } catch (cause) {
    if (cancel?.cancelled == true) throw _stopped;
    throw toAiError(cause).redacted(secrets);
  } finally {
    if (!handedOff) conn.close();
  }
}

Future<Object?> getJson(
  String url, {
  required Map<String, String> headers,
  Duration timeout = const Duration(seconds: 10),
  AiCancel? cancel,
  Iterable<String> secrets = const [],
}) async {
  final client = http.Client();
  try {
    final res = await _untilAbort(cancel, () => client.get(Uri.parse(url), headers: headers).timeout(timeout));
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw classify(res.statusCode, text, retryAfter: _retryAfter(res.headers), secrets: secrets);
    }
    try {
      return jsonDecode(text);
    } on FormatException {
      throw AiError(AiErrorKind.server, 'The model list response was not valid JSON', res.statusCode);
    }
  } catch (cause) {
    if (cancel?.cancelled == true) throw _stopped;
    throw toAiError(cause).redacted(secrets);
  } finally {
    client.close();
  }
}

Duration? _delayFromHeader(String? value, int microsPerUnit) {
  final amount = double.tryParse(value?.trim() ?? '');
  if (amount == null || !amount.isFinite || amount < 0 || amount > 0x7fffffffffffffff ~/ microsPerUnit) return null;
  return Duration(microseconds: (amount * microsPerUnit).ceil());
}

Duration? _retryAfter(Map<String, String> headers) {
  String? header(String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value.trim();
    }
    return null;
  }

  final milliseconds = _delayFromHeader(header('retry-after-ms'), Duration.microsecondsPerMillisecond);
  if (milliseconds != null) return milliseconds;
  final value = header('retry-after');
  if (value == null) return null;
  final seconds = _delayFromHeader(value, Duration.microsecondsPerSecond);
  if (seconds != null) return seconds;
  try {
    final wait = HttpDate.parse(value).difference(DateTime.now());
    return wait.isNegative ? Duration.zero : wait;
  } on Exception {
    return null;
  }
}

Future<String> _safeText(http.StreamedResponse res) async {
  try {
    return utf8.decode(await res.stream.toBytes(), allowMalformed: true);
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

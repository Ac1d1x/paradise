import 'dart:async';
import 'dart:convert';

/// Scrubs every credential the caller knows about out of a message before it
/// reaches a log, a bulletin or an exported diagnostics file.
///
/// It lives beside [AiError] rather than in the request log because redaction
/// is what an error is for: the log is one consumer, and putting it there made
/// the log and the error type import each other. A plain string function has no
/// business depending on the module that happens to call it first.
///
/// Each secret is matched in four shapes, because a key can reach a message as
/// a bare string, URL encoded, query encoded, or JSON escaped inside a body.
/// Matching only the bare form leaves the other three in the log.
final _credentials = RegExp(
  r'''(\b(?:(?:api[_-]?key|key|secret|x-(?:goog-)?api-key)["']?\s*[:=]\s*|Bearer\s+))(?:\[redacted\]|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^\s&,;"'<>}\]]+)''',
  caseSensitive: false,
);

String redactSecrets(String text, Iterable<String> secrets) {
  final variants = <String>{};
  for (final secret in secrets) {
    if (secret.trim().isEmpty) continue;
    final encoded = jsonEncode(secret);
    variants.addAll({
      secret,
      Uri.encodeComponent(secret),
      Uri.encodeQueryComponent(secret),
      encoded.substring(1, encoded.length - 1),
    });
  }
  final ordered = variants.toList()
    ..sort((left, right) => right.length.compareTo(left.length));
  final known = ordered.isEmpty
      ? null
      : RegExp([r'\[redacted\]', ...ordered.map(RegExp.escape)].join('|'));
  String scrub(String value) => known == null ? value : value.replaceAll(known, '[redacted]');
  final result = StringBuffer();
  var offset = 0;
  for (final match in _credentials.allMatches(text)) {
    if (match.start < offset) continue;
    final prefix = match[1]!;
    final knownEnd = known?.matchAsPrefix(text, match.start + prefix.length)?.end;
    result
      ..write(scrub(text.substring(offset, match.start)))
      ..write(prefix)
      ..write('[redacted]');
    offset = knownEnd != null && knownEnd > match.end ? knownEnd : match.end;
  }
  result.write(scrub(text.substring(offset)));
  return result.toString();
}

// failures are classified so the chain knows what is worth retrying and what
// has to fall through to the next node right away
enum AiErrorKind { auth, badRequest, notFound, quota, rate, server, network, timeout, contextOverflow, aborted, empty, unknown }

const _retryable = {
  AiErrorKind.rate,
  AiErrorKind.server,
  AiErrorKind.network,
  AiErrorKind.timeout,
  AiErrorKind.contextOverflow,
  // A model that streams its whole answer into the reasoning block and never
  // closes it leaves nothing visible, which looks like a failure but is a
  // glitch a second attempt does not repeat. Without this the chain treated it
  // as terminal and gave up on the node however many retries it was given.
  AiErrorKind.empty,
};

class AiError implements Exception {
  const AiError(AiErrorKind kind, String message, [int status = 0, Duration? retryAfter]) : this._(kind, message, status, retryAfter);

  const AiError._(this.kind, this.message, this.status, this.retryAfter, {this.isHtml = false});

  final AiErrorKind kind;
  final String message;
  final int status;
  final Duration? retryAfter;
  final bool isHtml;

  bool get retryable => kind == AiErrorKind.unknown ? status == 0 : _retryable.contains(kind);

  AiError redacted(Iterable<String> secrets) => AiError._(kind, redactSecrets(message, secrets), status, retryAfter, isHtml: isHtml);

  @override
  String toString() => message;
}

// set by Store.stop so an in flight request can bail between chunks
// listeners exist so a pending backoff sleep wakes up instead of running its clock
class AiCancel implements Exception {
  final List<void Function()> _listeners = [];
  bool _cancelled = false;

  bool get cancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in [..._listeners]) {
      l();
    }
    _listeners.clear();
  }

  void addListener(void Function() l) {
    if (_cancelled) {
      l();
      return;
    }
    _listeners.add(l);
  }

  void removeListener(void Function() l) => _listeners.remove(l);
}

const _overflowHints = [
  'context length',
  'context_length',
  'maximum context',
  'too many tokens',
  'request too large',
  'prompt is too long',
  'reduce the length',
  'input is too long',
  'token count',
  'exceeds the maximum',
  'input length and `max_tokens` exceed',
];

const _quotaHints = [
  'insufficient',
  'quota',
  'billing',
  'payment required',
  'credit balance',
  'arrears',
  'exceeded your current quota',
  '余额',
  '欠费',
];

AiErrorKind classifyMessage(String message) {
  final lower = message.toLowerCase();
  if (_overflowHints.any(lower.contains)) return AiErrorKind.contextOverflow;
  if (const ['rate limit', 'rate_limit', 'too many requests', 'resource_exhausted'].any(lower.contains)) return AiErrorKind.rate;
  if (_quotaHints.any(lower.contains)) return AiErrorKind.quota;
  if (const ['authentication', 'unauthenticated', 'unauthorized', 'forbidden', 'permission_denied', 'permission_error', 'invalid_api_key', 'invalid api key', 'incorrect api key'].any(lower.contains)) return AiErrorKind.auth;
  if (const ['not found', 'not_found'].any(lower.contains)) return AiErrorKind.notFound;
  if (const ['timeout', 'timed out', 'deadline_exceeded'].any(lower.contains)) return AiErrorKind.timeout;
  if (const ['overloaded', 'server_error', 'api_error', 'internal error', 'internal_server_error', 'unavailable'].any(lower.contains)) return AiErrorKind.server;
  if (const ['invalid_request', 'invalid_argument', 'bad request'].any(lower.contains)) return AiErrorKind.badRequest;
  return AiErrorKind.unknown;
}

final _htmlStart = RegExp(r'^\s*(?:<!doctype|<html\b)', caseSensitive: false);

AiError classify(int status, String body, {Duration? retryAfter, Iterable<String> secrets = const []}) {
  final html = _htmlStart.hasMatch(body);
  final message = html ? '' : _extractMessage(body);
  final kind = _classifyStatus(status, message);
  final detail = html ? 'The gateway returned an HTML page (HTTP $status)' : _or(message, 'Request failed ($status)');
  return AiError._(kind, _short(redactSecrets(detail, secrets)), status, retryAfter, isHtml: html);
}

AiErrorKind _classifyStatus(int status, String message) => switch (status) {
  400 => _classifyBadRequest(message),
  401 || 403 => AiErrorKind.auth,
  402 => AiErrorKind.quota,
  404 || 405 || 410 || 422 => AiErrorKind.notFound,
  408 => AiErrorKind.timeout,
  413 => AiErrorKind.contextOverflow,
  429 => AiErrorKind.rate,
  >= 500 => AiErrorKind.server,
  _ => classifyMessage(message),
};

AiErrorKind _classifyBadRequest(String message) {
  final kind = classifyMessage(message);
  return kind == AiErrorKind.contextOverflow || kind == AiErrorKind.quota ? kind : AiErrorKind.badRequest;
}

AiError? streamErrorOf(Map<String, dynamic> payload, {Iterable<String> secrets = const []}) {
  final raw = payload['error'];
  if (raw is! Map && raw is! String) return null;
  final error = raw is Map ? raw : const {};
  final codes = [error['code'], error['type'], error['status'], payload['code'], payload['status']];
  final statuses = [error['statusCode'], error['status_code'], payload['statusCode'], payload['status_code'], ...codes];
  final status = statuses.map((value) => int.tryParse('$value')).whereType<int>().firstWhere(
    (value) => value >= 400 && value <= 599,
    orElse: () => 0,
  );
  final message = _errorMessage(raw, payload) ?? 'The provider returned an error event';
  final kind = _classifyStatus(status, '${codes.whereType<String>().join(' ')} $message');
  return AiError(kind, _short(redactSecrets(message, secrets)), status);
}

String _or(String value, String fallback) => value.trim().isEmpty ? fallback : value;

String _short(String value) => value.length > 400 ? String.fromCharCodes(value.runes.take(400)) : value;

String extractMessage(String body) => _short(_extractMessage(body));

String _extractMessage(String body) {
  try {
    final parsed = jsonDecode(body);
    if (parsed is Map) {
      final message = _errorMessage(parsed['error'], parsed);
      if (message != null) return message;
    }
  } catch (_) {
    // not json, fall through to the raw body
  }
  return body.trim();
}

String? _errorMessage(Object? raw, Map payload) {
  final error = raw is Map ? raw : const {};
  for (final field in [raw, error['message'], payload['message'], error['type'], error['code'], error['status']]) {
    if (field is String && field.trim().isNotEmpty) return field.trim();
  }
  return null;
}

AiError toAiError(Object cause) {
  if (cause is AiError) return cause;
  if (cause is AiCancel) return const AiError(AiErrorKind.aborted, 'Stopped');
  if (cause is TimeoutException) return const AiError(AiErrorKind.timeout, 'Request timed out');
  final text = cause is Exception ? _describe(cause) : cause.toString();
  final lower = text.toLowerCase();
  if (const ['timeout', 'timed out'].any(lower.contains)) return AiError(AiErrorKind.timeout, text);
  if (const ['network', 'socket', 'fetch', 'connection'].any(cause.toString().toLowerCase().contains)) {
    return AiError(AiErrorKind.network, text);
  }
  return AiError(classifyMessage(text), text);
}

// socketexception prefixes its type name onto the message, the chain shows it verbatim
String _describe(Exception e) {
  final t = e.toString();
  final prefix = '${e.runtimeType}: ';
  return t.startsWith(prefix) ? t.substring(prefix.length) : t;
}

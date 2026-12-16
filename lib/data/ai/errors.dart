import 'dart:async';
import 'dart:convert';

final _credentialPattern = RegExp(
  r'''(\b(?:(?:api[_-]?key|key|secret|x-(?:goog-)?api-key|authorization)["']?\s*[:=]\s*|Bearer\s+))(?:\[redacted\]|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^\s&,;"'<>}\]]+)''',
  caseSensitive: false,
);

/// Masks known secrets and common credential patterns before logging or UI display.
String redactSecrets(String text, Iterable<String> secrets) {
  final variants = <String>{};
  for (final secret in secrets) {
    final trimmed = secret.trim();
    if (trimmed.isEmpty) continue;
    final encoded = jsonEncode(trimmed);
    variants.addAll({
      trimmed,
      Uri.encodeComponent(trimmed),
      Uri.encodeQueryComponent(trimmed),
      encoded.substring(1, encoded.length - 1),
    });
  }
  final ordered = variants.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  final known = ordered.isEmpty
      ? null
      : RegExp([r'\[redacted\]', ...ordered.map(RegExp.escape)].join('|'));

  String scrub(String value) =>
      known == null ? value : value.replaceAll(known, '[redacted]');

  final out = StringBuffer();
  var offset = 0;
  for (final match in _credentialPattern.allMatches(text)) {
    if (match.start < offset) continue;
    final prefix = match[1]!;
    final knownEnd =
        known?.matchAsPrefix(text, match.start + prefix.length)?.end;
    out
      ..write(scrub(text.substring(offset, match.start)))
      ..write(prefix)
      ..write('[redacted]');
    offset = knownEnd != null && knownEnd > match.end ? knownEnd : match.end;
  }
  out.write(scrub(text.substring(offset)));
  return out.toString();
}

enum AiErrorKind {
  auth,
  badRequest,
  notFound,
  quota,
  rate,
  server,
  network,
  timeout,
  contextOverflow,
  aborted,
  empty,
  unknown,
}

class AiError implements Exception {
  const AiError(
    this.kind,
    this.message, [
    this.status = 0,
    this.retryAfter,
  ]) : isHtml = false;

  const AiError._(
    this.kind,
    this.message,
    this.status,
    this.retryAfter, {
    this.isHtml = false,
  });

  final AiErrorKind kind;
  final String message;
  final int status;
  final Duration? retryAfter;
  final bool isHtml;

  /// Switching to another key in the pool may recover from this error,
  /// but retrying the same exhausted set of keys after a wait will not.
  bool get isKeyFatal => kind == AiErrorKind.auth || kind == AiErrorKind.quota;

  /// Neither rotating keys nor retrying will fix a malformed request or missing model.
  bool get isRequestFatal =>
      kind == AiErrorKind.badRequest || kind == AiErrorKind.notFound;

  bool get isOverflow => kind == AiErrorKind.contextOverflow;

  bool get isAborted => kind == AiErrorKind.aborted;

  /// Transient errors worth rotating keys and retrying across rounds.
  bool get isRetryable => switch (kind) {
        AiErrorKind.rate ||
        AiErrorKind.server ||
        AiErrorKind.network ||
        AiErrorKind.timeout ||
        AiErrorKind.empty =>
          true,
        AiErrorKind.unknown => status == 0 || status >= 500,
        _ => false,
      };

  AiError redacted(Iterable<String> secrets) => AiError._(
        kind,
        redactSecrets(message, secrets),
        status,
        retryAfter,
        isHtml: isHtml,
      );

  @override
  String toString() => message;
}

class AiCancel implements Exception {
  final List<void Function()> _listeners = [];
  bool _cancelled = false;

  bool get cancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in [..._listeners]) {
      listener();
    }
    _listeners.clear();
  }

  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) => _listeners.remove(listener);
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
  if (const [
    'rate limit',
    'rate_limit',
    'too many requests',
    'resource_exhausted',
  ].any(lower.contains)) {
    return AiErrorKind.rate;
  }
  if (_quotaHints.any(lower.contains)) return AiErrorKind.quota;
  if (const [
    'authentication',
    'unauthenticated',
    'unauthorized',
    'forbidden',
    'permission_denied',
    'permission_error',
    'invalid_api_key',
    'invalid api key',
    'incorrect api key',
  ].any(lower.contains)) {
    return AiErrorKind.auth;
  }
  if (const ['not found', 'not_found'].any(lower.contains)) {
    return AiErrorKind.notFound;
  }
  if (const ['timeout', 'timed out', 'deadline_exceeded'].any(lower.contains)) {
    return AiErrorKind.timeout;
  }
  if (const [
    'overloaded',
    'server_error',
    'api_error',
    'internal error',
    'internal_server_error',
    'unavailable',
  ].any(lower.contains)) {
    return AiErrorKind.server;
  }
  if (const ['invalid_request', 'invalid_argument', 'bad request']
      .any(lower.contains)) {
    return AiErrorKind.badRequest;
  }
  return AiErrorKind.unknown;
}

final _htmlStart = RegExp(r'^\s*(?:<!doctype|<html\b)', caseSensitive: false);

AiError classifyHttpError(
  int status,
  String body, {
  Duration? retryAfter,
  Iterable<String> secrets = const [],
}) {
  final html = _htmlStart.hasMatch(body);
  final message = html ? '' : _extractMessage(body);
  final kind = _classifyStatus(
      status, status == 400 && !html ? '$message $body' : message);
  final detail = html
      ? 'Gateway returned an HTML page (HTTP $status)'
      : (message.trim().isEmpty ? 'Request failed (HTTP $status)' : message);
  return AiError._(
    kind,
    _short(redactSecrets(detail, secrets)),
    status,
    retryAfter,
    isHtml: html,
  );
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
  return kind == AiErrorKind.contextOverflow ||
          kind == AiErrorKind.quota ||
          kind == AiErrorKind.auth ||
          kind == AiErrorKind.rate
      ? kind
      : AiErrorKind.badRequest;
}

AiError? classifyStreamError(
  Map<String, dynamic> payload, {
  Iterable<String> secrets = const [],
}) {
  final raw = payload['error'];
  if (raw is! Map && raw is! String) return null;
  final error = raw is Map ? raw : const {};
  final codes = [
    error['code'],
    error['type'],
    error['status'],
    payload['code'],
    payload['status'],
  ];
  final statuses = [
    error['statusCode'],
    error['status_code'],
    payload['statusCode'],
    payload['status_code'],
    ...codes,
  ];
  final status = statuses
      .map((v) => int.tryParse('$v'))
      .whereType<int>()
      .firstWhere((v) => v >= 400 && v <= 599, orElse: () => 0);
  final message =
      _errorMessage(raw, payload) ?? 'The provider returned an error event';
  final kind = _classifyStatus(
      status, '${codes.whereType<String>().join(' ')} $message');
  return AiError(kind, _short(redactSecrets(message, secrets)), status);
}

String extractMessage(String body) => _short(_extractMessage(body));

String _extractMessage(String body) {
  try {
    final parsed = jsonDecode(body);
    if (parsed is Map) {
      final msg = _errorMessage(parsed['error'], parsed);
      if (msg != null) return msg;
    }
  } catch (_) {}
  return body.trim();
}

String? _errorMessage(Object? raw, Map payload) {
  final error = raw is Map ? raw : const {};
  for (final field in [
    raw,
    error['message'],
    payload['message'],
    error['type'],
    error['code'],
    error['status'],
  ]) {
    if (field is String && field.trim().isNotEmpty) return field.trim();
  }
  return null;
}

String _short(String value) =>
    value.length > 400 ? String.fromCharCodes(value.runes.take(400)) : value;

AiError toAiError(Object cause) {
  if (cause is AiError) return cause;
  if (cause is AiCancel) return const AiError(AiErrorKind.aborted, 'Stopped');
  if (cause is TimeoutException) {
    return const AiError(AiErrorKind.timeout, 'Request timed out');
  }
  final text = cause is Exception ? _describe(cause) : cause.toString();
  final lower = text.toLowerCase();
  if (const ['timeout', 'timed out'].any(lower.contains)) {
    return AiError(AiErrorKind.timeout, text);
  }
  if (const ['network', 'socket', 'fetch', 'connection', 'handshake', 'tls']
      .any(cause.toString().toLowerCase().contains)) {
    return AiError(AiErrorKind.network, text);
  }
  return AiError(classifyMessage(text), text);
}

String _describe(Exception e) {
  final text = e.toString();
  final prefix = '${e.runtimeType}: ';
  return text.startsWith(prefix) ? text.substring(prefix.length) : text;
}

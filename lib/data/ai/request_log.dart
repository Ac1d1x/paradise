import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'errors.dart';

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

class RequestLogEntry {
  const RequestLogEntry({
    required this.at,
    required this.kind,
    required this.providerName,
    required this.model,
    required this.keyLabel,
    required this.protocol,
    required this.outcome,
    this.status = 0,
    this.errorKind,
    this.message = '',
    this.ttftMs = 0,
    this.totalMs = 0,
    this.attempts = 1,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cacheReadTokens = 0,
    this.cacheWriteTokens = 0,
  });

  final DateTime at;
  final String kind;
  final String providerName;
  final String model;
  final String keyLabel;
  final String protocol;
  final String outcome;
  final int status;
  final AiErrorKind? errorKind;
  final String message;
  final int ttftMs;
  final int totalMs;
  final int attempts;
  final int inputTokens;
  final int outputTokens;
  final int cacheReadTokens;
  final int cacheWriteTokens;

  RequestLogEntry redacted(Iterable<String> secrets) {
    String safe(String value) =>
        redactSecrets(value, secrets).split(RegExp(r'[\r\n\t]+')).join(' ');
    final detail = safe(message);
    return RequestLogEntry(
      at: at,
      kind: safe(kind),
      providerName: safe(providerName),
      model: safe(model),
      keyLabel: safe(keyLabel),
      protocol: safe(protocol),
      outcome: safe(outcome),
      status: status,
      errorKind: errorKind,
      message: detail.runes.length > 200
          ? String.fromCharCodes(detail.runes.take(200))
          : detail,
      ttftMs: ttftMs,
      totalMs: totalMs,
      attempts: attempts,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      cacheReadTokens: cacheReadTokens,
      cacheWriteTokens: cacheWriteTokens,
    );
  }
}

class RequestLog extends ChangeNotifier {
  RequestLog({Iterable<String> Function()? secrets}) : _secrets = secrets;

  static const cap = 100;
  final Iterable<String> Function()? _secrets;
  final _entries = <RequestLogEntry>[];

  List<RequestLogEntry> get entries => List.unmodifiable(_entries);

  void add(RequestLogEntry entry, {Iterable<String> secrets = const []}) {
    _entries.insert(0, entry.redacted([...?_secrets?.call(), ...secrets]));
    if (_entries.length > cap) _entries.removeLast();
    notifyListeners();
  }

  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }

  String export() => _entries
      .map((entry) => [
            entry.at.toIso8601String(),
            entry.kind,
            entry.providerName,
            entry.model,
            entry.keyLabel,
            entry.protocol,
            entry.outcome,
            if (entry.status != 0) 'HTTP ${entry.status}',
            if (entry.errorKind != null) entry.errorKind!.name,
            'TTFT=${entry.ttftMs}ms',
            'total=${entry.totalMs}ms',
            'attempts=${entry.attempts}',
            if (entry.inputTokens > 0) 'in=${entry.inputTokens}',
            if (entry.outputTokens > 0) 'out=${entry.outputTokens}',
            if (entry.cacheReadTokens > 0)
              'cache_read=${entry.cacheReadTokens}',
            if (entry.cacheWriteTokens > 0)
              'cache_write=${entry.cacheWriteTokens}',
            if (entry.message.isNotEmpty) entry.message,
          ].join('\t'))
      .join('\n');
}

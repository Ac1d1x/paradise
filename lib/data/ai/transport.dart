import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:http/http.dart' as http;

import '../../app_info.dart' show defaultUserAgent;
import 'errors.dart';
import 'registry.dart';
import 'schema.dart';

/// Tests can supply a client per request. Cancellable exchanges own their
/// connection until the body has been consumed or explicitly abandoned.
http.Client Function()? httpClientFactory;

class SseEvent {
  const SseEvent(this.data, this.event);

  final String data;
  final String event;
}

class LiveResponse {
  LiveResponse(
    this.response, {
    http.Client? ownedClient,
    this.onClose,
    Iterable<String> secrets = const [],
  })  : _ownedClient = ownedClient,
        _secrets = secrets;

  final http.StreamedResponse response;
  final http.Client? _ownedClient;
  final void Function()? onClose;

  Future<List<int>> bytes(Duration timeout, AiCancel? cancel) =>
      _untilAbort(cancel, () => response.stream.toBytes().timeout(timeout));
  final Iterable<String> _secrets;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    onClose?.call();
    _ownedClient?.close();
  }
}

class ModelListResult {
  const ModelListResult({
    required this.models,
    required this.source,
    required this.fetchedAt,
    this.warning,
    bool? connected,
    this.error,
  }) : connected = connected ?? (source == ModelSource.api);

  final List<ModelEntry> models;
  final ModelSource source;
  final int fetchedAt;
  final String? warning;
  final bool connected;
  final AiError? error;

  bool get ok => connected && source == ModelSource.api && error == null;
}

final _leadingSlashes = RegExp(r'^/+');
final _trailingSlashes = RegExp(r'/+$');

String joinUrl(String base, String path) {
  final cleanBase = base.trim();
  final cleanPath = path.trim();
  final root = Uri.tryParse(cleanBase);
  final endpoint = Uri.tryParse(cleanPath.replaceFirst(_leadingSlashes, '/'));
  if (endpoint == null) return cleanPath;
  final absolute = endpoint.hasAuthority &&
      (endpoint.scheme == 'https' || endpoint.scheme == 'http');
  final Uri target;
  if (absolute) {
    target = endpoint;
  } else {
    if (root == null) return cleanBase;
    final basePath = root.path.replaceFirst(_trailingSlashes, '');
    final endpointPath = endpoint.path.replaceFirst(_leadingSlashes, '');
    target = root.replace(
      path: endpoint.path.isEmpty ? basePath : '$basePath/$endpointPath',
    );
  }
  final url = target.removeFragment();
  if (root == null || root.query.isEmpty) {
    return endpoint.hasQuery
        ? url.replace(query: endpoint.query).toString()
        : url.toString();
  }
  if (endpoint.query.isEmpty) return url.replace(query: root.query).toString();
  return url.replace(
    queryParameters: {
      ...root.queryParametersAll,
      ...endpoint.queryParametersAll,
    },
  ).toString();
}

String withQueryKey(HttpEndpoint provider, String url, String apiKey) {
  if (apiKey.isEmpty || provider.authMode != AuthMode.queryKey) return url;
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  return uri.replace(
      queryParameters: {...uri.queryParametersAll, 'key': apiKey}).toString();
}

/// Builds request headers with deterministic precedence:
/// protocol defaults < globalHeaders < provider.headers < auth < sessionHeader < User-Agent.
Map<String, String> buildHeaders(
  HttpEndpoint provider,
  String apiKey, {
  ApiProtocol? protocol,
  AiGatewaySettings? settings,
  String? sessionId,
}) {
  final effectiveProtocol = protocol ?? provider.protocol;
  final headers = <String, String>{};
  void put(String key, String value) {
    headers.removeWhere((k, _) => k.toLowerCase() == key.toLowerCase());
    headers[key] = value;
  }

  if (effectiveProtocol == ApiProtocol.anthropic) {
    put('anthropic-version', '2023-06-01');
  }

  settings?.globalHeaders.forEach((k, v) {
    if (k.trim().isNotEmpty) put(k.trim(), v);
  });

  var providerUa = false;
  provider.headers.forEach((k, v) {
    final key = k.trim();
    if (key.isEmpty) return;
    if (key.toLowerCase() == 'user-agent') providerUa = true;
    put(key, v);
  });

  if (apiKey.isNotEmpty) {
    switch (provider.authMode) {
      case AuthMode.bearer:
        put('Authorization', 'Bearer $apiKey');
      case AuthMode.xApiKey:
        put('x-api-key', apiKey);
      case AuthMode.queryKey:
        break;
      case AuthMode.customHeader:
        final headerName = provider.authHeader.trim().isEmpty
            ? 'Authorization'
            : provider.authHeader.trim();
        final prefix = provider.authPrefix;
        put(headerName, prefix.isEmpty ? apiKey : '$prefix$apiKey');
    }
  }

  final sid = sessionId?.trim() ?? '';
  final pinHeader = provider.compat.sessionHeader.trim();
  if (sid.isNotEmpty && pinHeader.isNotEmpty) {
    if (!headers.keys.any((k) => k.toLowerCase() == pinHeader.toLowerCase())) {
      put(pinHeader, sid);
    }
  }

  final ownUa = provider.userAgent.trim();
  final globalUa = settings?.userAgent.trim() ?? '';
  if (ownUa.isNotEmpty) {
    put('User-Agent', ownUa);
  } else if (providerUa) {
    // Kept from provider.headers
  } else if (globalUa.isNotEmpty) {
    put('User-Agent', globalUa);
  } else if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
    put('User-Agent', defaultUserAgent);
  }

  return headers;
}

const _stopped = AiError(AiErrorKind.aborted, 'Stopped');

Future<T> _untilAbort<T>(AiCancel? cancel, Future<T> Function() run) async {
  if (cancel == null) return run();
  if (cancel.cancelled) throw _stopped;
  final aborted = Completer<Never>();
  aborted.future.ignore();
  void onAbort() {
    if (!aborted.isCompleted) aborted.completeError(_stopped);
  }

  cancel.addListener(onAbort);
  try {
    final result = await Future.any<T>([run(), aborted.future]);
    if (cancel.cancelled) throw _stopped;
    return result;
  } catch (_) {
    if (cancel.cancelled) throw _stopped;
    rethrow;
  } finally {
    cancel.removeListener(onAbort);
  }
}

Future<LiveResponse> postJsonStream(
  String url, {
  required Map<String, String> headers,
  required Object body,
  Duration timeout = const Duration(seconds: 20),
  AiCancel? cancel,
  Iterable<String> secrets = const [],
  http.Client? client,
}) async {
  final conn = client ?? httpClientFactory?.call() ?? http.Client();
  final owned = client == null ? conn : null;
  final abort = Completer<void>();
  void stop() {
    if (!abort.isCompleted) abort.complete();
  }

  cancel?.addListener(stop);
  var handedOff = false;
  try {
    if (cancel?.cancelled == true) throw _stopped;
    final req = http.AbortableRequest('POST', Uri.parse(url),
        abortTrigger: abort.future)
      ..headers.addAll({'Content-Type': 'application/json', ...headers})
      ..body = jsonEncode(body);
    final res =
        await _untilAbort(cancel, () => conn.send(req).timeout(timeout));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      handedOff = true;
      return LiveResponse(res, ownedClient: owned, secrets: secrets,
          onClose: () {
        cancel?.removeListener(stop);
        stop();
      });
    }
    final text = await _untilAbort(
      cancel,
      () => _safeText(res).timeout(timeout, onTimeout: () => ''),
    );
    throw classifyHttpError(
      res.statusCode,
      text,
      retryAfter: parseRetryAfter(res.headers),
      secrets: secrets,
    );
  } catch (cause) {
    if (cancel?.cancelled == true) throw _stopped;
    throw toAiError(cause).redacted(secrets);
  } finally {
    if (!handedOff) {
      cancel?.removeListener(stop);
      stop();
      owned?.close();
    }
  }
}

Future<Object?> getJson(
  String url, {
  required Map<String, String> headers,
  Duration timeout = const Duration(seconds: 15),
  AiCancel? cancel,
  Iterable<String> secrets = const [],
  http.Client? client,
}) async {
  final conn = client ?? httpClientFactory?.call() ?? http.Client();
  final owned = client == null ? conn : null;
  final abort = Completer<void>();
  void stop() {
    if (!abort.isCompleted) abort.complete();
  }

  cancel?.addListener(stop);
  try {
    final res = await _untilAbort(
      cancel,
      () async {
        final request = http.AbortableRequest('GET', Uri.parse(url),
            abortTrigger: abort.future)
          ..headers.addAll(headers);
        return conn
            .send(request)
            .then(http.Response.fromStream)
            .timeout(timeout);
      },
    );
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw classifyHttpError(
        res.statusCode,
        text,
        retryAfter: parseRetryAfter(res.headers),
        secrets: secrets,
      );
    }
    try {
      return jsonDecode(text);
    } on FormatException {
      throw AiError(
        AiErrorKind.server,
        'The response was not valid JSON',
        res.statusCode,
      );
    }
  } catch (cause) {
    if (cancel?.cancelled == true) throw _stopped;
    throw toAiError(cause).redacted(secrets);
  } finally {
    cancel?.removeListener(stop);
    stop();
    owned?.close();
  }
}

Future<List<int>> postProviderBytes(
  HttpEndpoint provider,
  String path,
  String apiKey, {
  required Object body,
  required Duration timeout,
  AiGatewaySettings? settings,
  AiCancel? cancel,
  TimeoutPolicy? timeoutPolicy,
  Iterable<String> secrets = const [],
}) async {
  final allSecrets = [apiKey, ...secrets];
  final policy = timeoutPolicy ?? provider.timeout;
  final connect = Duration(milliseconds: policy?.connectMs ?? 0);
  final total = Duration(milliseconds: policy?.totalMs ?? 0);
  final connectLimit = connect > Duration.zero ? connect : timeout;
  final clock = Stopwatch()..start();
  final live = await postJsonStream(
    withQueryKey(provider, joinUrl(provider.baseUrl, path), apiKey),
    headers: buildHeaders(provider, apiKey, settings: settings),
    body: body,
    timeout:
        total > Duration.zero && total < connectLimit ? total : connectLimit,
    cancel: cancel,
    secrets: allSecrets,
  );
  try {
    if (cancel?.cancelled == true) throw _stopped;
    final remaining = total > Duration.zero ? total - clock.elapsed : timeout;
    if (remaining <= Duration.zero) {
      throw const AiError(AiErrorKind.timeout, 'Request timed out');
    }
    return await _untilAbort(
      cancel,
      () => live.response.stream.toBytes().timeout(remaining),
    );
  } catch (cause) {
    if (cancel?.cancelled == true) throw _stopped;
    throw toAiError(cause).redacted(allSecrets);
  } finally {
    live.close();
  }
}

final _sseSplitRe = RegExp(r'\r?\n\r?\n');

SseEvent parseSseEvent(String raw) {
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

Stream<SseEvent> readSse(
  LiveResponse live, {
  Duration firstEvent = const Duration(seconds: 45),
  Duration idle = const Duration(seconds: 60),
  Duration total = Duration.zero,
  AiCancel? cancel,
}) {
  late final StreamController<SseEvent> controller;
  late final void Function() onAbort;
  StreamSubscription<String>? sub;
  Timer? activityTimer;
  Timer? totalTimer;
  var finished = false;
  var gotEvent = false;
  var buffer = '';

  void finish([AiError? error, bool consumerCancelled = false]) {
    if (finished) return;
    finished = true;
    activityTimer?.cancel();
    totalTimer?.cancel();
    cancel?.removeListener(onAbort);
    sub?.cancel().ignore();
    live.close();
    if (!consumerCancelled) {
      final failure = cancel?.cancelled == true ? _stopped : error;
      if (failure != null) controller.addError(failure);
    }
    controller.close();
  }

  void armActivity() {
    activityTimer?.cancel();
    final wait = gotEvent ? idle : firstEvent;
    if (finished || controller.isPaused || wait <= Duration.zero) return;
    activityTimer = Timer(wait, () {
      finish(
        AiError(
          AiErrorKind.timeout,
          gotEvent ? 'SSE idle timeout' : 'SSE first event timeout',
        ),
      );
    });
  }

  void handle(String raw) {
    final event = parseSseEvent(raw);
    if (event.data.trim() == '[DONE]') {
      finish();
    } else if (event.data.isNotEmpty) {
      gotEvent = true;
      armActivity();
      controller.add(event);
    }
  }

  onAbort = () => finish(_stopped);
  controller = StreamController<SseEvent>(
    onListen: () {
      cancel?.addListener(onAbort);
      if (finished) return;
      armActivity();
      if (total > Duration.zero) {
        totalTimer = Timer(
          total,
          () => finish(const AiError(AiErrorKind.timeout, 'SSE total timeout')),
        );
      }
      sub = live.response.stream.transform(utf8.decoder).listen(
            (chunk) {
              buffer += chunk;
              while (!finished) {
                final sep = _sseSplitRe.firstMatch(buffer);
                if (sep == null) break;
                final raw = buffer.substring(0, sep.start);
                buffer = buffer.substring(sep.end);
                handle(raw);
              }
            },
            onError: (Object cause) =>
                finish(toAiError(cause).redacted(live._secrets)),
            onDone: () {
              if (!finished && buffer.trim().isNotEmpty) handle(buffer);
              finish();
            },
          );
    },
    onPause: () {
      activityTimer?.cancel();
      sub?.pause();
    },
    onResume: () {
      armActivity();
      sub?.resume();
    },
    onCancel: () => finish(null, true),
  );
  return controller.stream;
}

Future<ModelListResult> fetchProviderModels(
  Provider provider,
  String apiKey, {
  AiGatewaySettings? settings,
  AiCancel? cancel,
  TimeoutPolicy? timeout,
  Iterable<String> secrets = const [],
}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  var connected = false;
  ModelListResult fail(AiError error) => ModelListResult(
        models: provider.models,
        source: provider.modelsSource,
        fetchedAt: now,
        connected: connected,
        warning: error.message,
        error: error,
      );

  if (provider.modelsPath.trim().isEmpty) {
    return fail(const AiError(
      AiErrorKind.notFound,
      'This provider has no model list endpoint',
    ));
  }
  if (apiKey.trim().isEmpty) {
    return fail(const AiError(AiErrorKind.auth, 'Add an API key first'));
  }

  final allSecrets = [apiKey, ...secrets];
  final policy = timeout ??
      (settings?.timeout ?? const TimeoutPolicy()).merge(provider.timeout);
  try {
    final data = await getJson(
      withQueryKey(
          provider, joinUrl(provider.baseUrl, provider.modelsPath), apiKey),
      headers: buildHeaders(provider, apiKey, settings: settings),
      timeout: Duration(milliseconds: policy.connectMs),
      cancel: cancel,
      secrets: allSecrets,
    );
    connected = true;
    if (data is Map<String, dynamic>) {
      final err = classifyStreamError(data, secrets: allSecrets);
      if (err != null) return fail(err);
    }
    final raw = _pickModelArray(data);
    if (raw.isEmpty) {
      return fail(const AiError(
        AiErrorKind.empty,
        'The provider returned an empty model list',
      ));
    }
    await warmCatalog();
    if (cancel?.cancelled == true) {
      return fail(const AiError(AiErrorKind.aborted, 'Stopped'));
    }
    final models = raw
        .map((e) =>
            _parseModelEntry(e, provider.id, crossProvider: !provider.relay))
        .where((m) => m.id.trim().isNotEmpty)
        .toList();
    if (models.isEmpty) {
      return fail(const AiError(
        AiErrorKind.empty,
        'The provider returned an empty model list',
      ));
    }
    return ModelListResult(
      models: mergeModels(provider, models),
      source: ModelSource.api,
      fetchedAt: now,
      connected: true,
    );
  } catch (cause) {
    final err = toAiError(cause).redacted(allSecrets);
    connected = connected || err.status >= 100;
    return fail(err);
  }
}

List<Map<String, dynamic>> _pickModelArray(Object? data) {
  if (data is List) {
    return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }
  if (data is Map) {
    for (final key in const ['data', 'models', 'result', 'items']) {
      final value = data[key];
      if (value is List) {
        return value
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
      }
    }
  }
  return const [];
}

ModelEntry _parseModelEntry(
  Map<String, dynamic> entry,
  String providerId, {
  bool crossProvider = true,
}) {
  final id = entry['id'] as String? ?? entry['name'] as String? ?? '';
  final top = entry['top_provider'] is Map
      ? (entry['top_provider'] as Map).cast<String, dynamic>()
      : null;
  final meta = entry['metadata'] is Map
      ? (entry['metadata'] as Map).cast<String, dynamic>()
      : null;
  final metaLimit = meta?['limit'] is Map
      ? (meta!['limit'] as Map).cast<String, dynamic>()
      : null;
  final metaMod = meta?['modalities'] is Map
      ? (meta!['modalities'] as Map).cast<String, dynamic>()
      : null;
  final arch = entry['architecture'] is Map
      ? (entry['architecture'] as Map).cast<String, dynamic>()
      : null;
  final caps = entry['capabilities'] is Map
      ? (entry['capabilities'] as Map).cast<String, dynamic>()
      : null;
  int? numOf(Object? v) => (v as num?)?.toInt();

  final context = numOf(top?['context_length']) ??
      numOf(top?['context_window']) ??
      numOf(entry['context_length']) ??
      numOf(entry['context_window']) ??
      numOf(metaLimit?['context']) ??
      numOf(metaLimit?['input']) ??
      0;
  final maxOut = numOf(entry['max_output_tokens']) ??
      numOf(entry['max_tokens']) ??
      numOf(top?['max_completion_tokens']) ??
      numOf(top?['max_output_tokens']) ??
      numOf(metaLimit?['output']) ??
      numOf(metaLimit?['max_output']) ??
      0;

  bool hasImage(Object? v) {
    if (v is! List) return false;
    for (final e in v) {
      final s = e.toString().toLowerCase();
      if (s == 'image' || s == 'video') return true;
    }
    return false;
  }

  final vision = (caps?['attachment'] == true) ||
      (caps?['vision'] == true) ||
      hasImage(arch?['input_modalities']) ||
      hasImage(metaMod?['input']);
  final reasoning =
      (caps?['reasoning'] == true) || (meta?['reasoning'] == true);
  final t2i =
      hasImage(arch?['output_modalities']) || hasImage(metaMod?['output']);

  return enrich(
    ModelEntry(
      id: id,
      name: entry['display_name'] as String? ?? entry['name'] as String? ?? id,
      contextWindow: context,
      maxOutput: maxOut,
      vision: vision,
      textToImage: t2i,
      reasoning: reasoning,
      source: ModelSource.api,
    ),
    providerId,
    crossProvider: crossProvider,
  );
}

Duration? _delayFromHeader(String? value, int microsPerUnit) {
  final amount = double.tryParse(value?.trim() ?? '');
  if (amount == null ||
      !amount.isFinite ||
      amount < 0 ||
      amount > 0x7fffffffffffffff ~/ microsPerUnit) {
    return null;
  }
  return Duration(microseconds: (amount * microsPerUnit).ceil());
}

Duration? parseRetryAfter(Map<String, String> headers) {
  String? header(String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value.trim();
    }
    return null;
  }

  final ms = _delayFromHeader(
    header('retry-after-ms'),
    Duration.microsecondsPerMillisecond,
  );
  if (ms != null) return ms;
  final value = header('retry-after');
  if (value == null) return null;
  final secs = _delayFromHeader(value, Duration.microsecondsPerSecond);
  if (secs != null) return secs;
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

Map<String, dynamic>? safeParseJson(String text) {
  try {
    final value = jsonDecode(text);
    return value is Map<String, dynamic> ? value : null;
  } catch (_) {
    return null;
  }
}

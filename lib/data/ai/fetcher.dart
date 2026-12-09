import 'dart:async';

import 'errors.dart';
import 'provider_model.dart';
import 'registry.dart';
import 'sse.dart';

import '../../app_info.dart' show defaultUserAgent;

class ModelListResult {
  const ModelListResult({
    required this.models,
    required this.source,
    required this.fetchedAt,
    this.warning,
    bool? connected,
    this.error,
  }) : connected = connected ?? (source == ModelSource.api);

  final List<ModelMeta> models;
  final ModelSource source;
  final int fetchedAt;
  final String? warning;

  /// Whether this fetch received an HTTP response, even if it failed.
  final bool connected;
  final AiError? error;

  /// Whether the models came from this fetch rather than a stored list.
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
  final absolute = endpoint.hasAuthority && (endpoint.scheme == 'https' || endpoint.scheme == 'http');
  final Uri target;
  if (absolute) {
    target = endpoint;
  } else {
    if (root == null) return cleanBase;
    final basePath = root.path.replaceFirst(_trailingSlashes, '');
    final endpointPath = endpoint.path.replaceFirst(_leadingSlashes, '');
    target = root.replace(path: endpoint.path.isEmpty ? basePath : '$basePath/$endpointPath');
  }
  final url = target.removeFragment();
  if (root == null || root.query.isEmpty) {
    return endpoint.hasQuery ? url.replace(query: endpoint.query).toString() : url.toString();
  }
  if (endpoint.query.isEmpty) return url.replace(query: root.query).toString();
  return url.replace(queryParameters: {...root.queryParametersAll, ...endpoint.queryParametersAll}).toString();
}

// header assembly, one place so every request shape stays consistent:
// global headers, then the provider's own, then auth, then the session pin,
// then the user agent. Later and more specific entries win on a repeated
// name, compared case insensitively as http header names are.
Map<String, String> authHeaders(Provider provider, String apiKey, {AiSettings? settings, String? sessionId}) {
  final headers = <String, String>{};
  void put(String key, String value) {
    headers.removeWhere((k, _) => k.toLowerCase() == key.toLowerCase());
    headers[key] = value;
  }

  if (provider.kind == ProviderKind.anthropic) put('anthropic-version', '2023-06-01');
  for (final h in settings?.globalHeaders ?? const <KeyValue>[]) {
    if (h.key.trim().isNotEmpty) put(h.key.trim(), h.value);
  }
  var providerUa = false;
  for (final h in provider.extraHeaders) {
    final key = h.key.trim();
    if (key.isEmpty) continue;
    if (key.toLowerCase() == 'user-agent') providerUa = true;
    put(key, h.value);
  }
  if (apiKey.isNotEmpty) {
    switch (provider.authStyle) {
      case AuthStyle.xApiKey:
        put('x-api-key', apiKey);
      case AuthStyle.bearer:
        put('Authorization', 'Bearer $apiKey');
      case AuthStyle.queryKey:
        break;
    }
  }
  final pin = provider.sessionHeader.trim();
  final id = sessionId?.trim() ?? '';
  if (id.isNotEmpty && provider.kind == ProviderKind.openaiResponses) {
    final host = (Uri.tryParse(provider.baseUrl.trim())?.host ?? '').toLowerCase();
    if (host == 'openrouter.ai' || host.endsWith('.openrouter.ai')) {
      put('x-session-id', id);
    } else {
      put('session-id', id);
      put('x-client-request-id', id);
    }
  }
  // an explicitly configured header wins over the automatic pin
  if (pin.isNotEmpty && id.isNotEmpty && !headers.keys.any((k) => k.toLowerCase() == pin.toLowerCase())) {
    put(pin, id);
  }
  // the user agent follows the same rule as every other header: the more
  // specific wins. The provider's own setting beats a User-Agent in the
  // provider's list, which beats the global setting, which beats one in the
  // global list, which beats the app default.
  final ownUa = provider.userAgent.trim();
  final globalUa = settings?.userAgent.trim() ?? '';
  if (ownUa.isNotEmpty) {
    put('User-Agent', ownUa);
  } else if (providerUa) {
    // already carried by the provider's own header list
  } else if (globalUa.isNotEmpty) {
    put('User-Agent', globalUa);
  } else if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
    put('User-Agent', defaultUserAgent);
  }
  return headers;
}

String withKeyInUrl(Provider provider, String url, String apiKey) {
  if (apiKey.isEmpty || provider.authStyle != AuthStyle.queryKey) return url;
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  return uri.replace(queryParameters: {...uri.queryParametersAll, 'key': apiKey}).toString();
}

Future<List<int>> postProviderBytes(
  Provider provider,
  String path,
  String apiKey, {
  required Object body,
  required Duration timeout,
  AiSettings? settings,
  AiCancel? cancel,
  NetPolicy? net,
  Iterable<String> secrets = const [],
}) async {
  const stopped = AiError(AiErrorKind.aborted, 'Stopped');
  final requestSecrets = [apiKey, ...secrets];
  final policy = net ?? provider.net;
  final connect = Duration(milliseconds: policy?.connectMs ?? 0);
  final total = Duration(milliseconds: policy?.totalMs ?? 0);
  final connectLimit = connect > Duration.zero ? connect : timeout;
  final clock = Stopwatch()..start();
  final live = await postJson(
    withKeyInUrl(provider, joinUrl(provider.baseUrl, path), apiKey),
    headers: authHeaders(provider, apiKey, settings: settings),
    body: body,
    timeout: total > Duration.zero && total < connectLimit ? total : connectLimit,
    cancel: cancel,
    secrets: requestSecrets,
  );
  final aborted = Completer<Never>();
  void onAbort() => aborted.completeError(stopped);
  try {
    if (cancel?.cancelled == true) throw stopped;
    final remaining = total > Duration.zero ? total - clock.elapsed : timeout;
    if (remaining <= Duration.zero) throw const AiError(AiErrorKind.timeout, 'Request timed out');
    final pending = live.response.stream.toBytes().timeout(remaining);
    if (cancel == null) return await pending;
    final result = Future.any<List<int>>([pending, aborted.future]);
    cancel.addListener(onAbort);
    final bytes = await result;
    if (cancel.cancelled) throw stopped;
    return bytes;
  } catch (cause) {
    if (cancel?.cancelled == true) throw stopped;
    throw toAiError(cause).redacted(requestSecrets);
  } finally {
    cancel?.removeListener(onAbort);
    live.close();
  }
}

// a dotted key writes into a nested object so gateways that need
// generation_config.foo can still be configured from the ui
Map<String, dynamic> applyExtraBody(Provider provider, Map<String, dynamic> body) {
  for (final item in provider.extraBody) {
    final key = item.key.trim();
    if (key.isEmpty) continue;
    if (key.startsWith('.')) {
      final path = key.substring(1).split('.');
      Map<String, dynamic> cursor = body;
      for (var i = 0; i < path.length - 1; i++) {
        final next = cursor[path[i]];
        if (next is! Map) cursor[path[i]] = <String, dynamic>{};
        cursor = (cursor[path[i]] as Map).cast<String, dynamic>();
      }
      cursor[path.last] = item.value;
    } else {
      body[key] = item.value;
    }
  }
  return body;
}

Future<ModelListResult> fetchProviderModels(
  Provider provider,
  String apiKey, {
  AiSettings? settings,
  AiCancel? cancel,
  NetPolicy? net,
  Iterable<String> secrets = const [],
}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  var connected = false;
  ModelListResult fallback(AiError error) => ModelListResult(
        models: provider.models,
        source: provider.modelsSource,
        fetchedAt: now,
        connected: connected,
        warning: error.message,
        error: error,
      );

  if (provider.modelsPath.trim().isEmpty) {
    return fallback(const AiError(AiErrorKind.notFound, 'This provider has no model list endpoint'));
  }
  if (apiKey.trim().isEmpty) {
    return fallback(const AiError(AiErrorKind.auth, 'Add an API key first'));
  }
  final requestSecrets = [apiKey, ...secrets];
  final policy = net ?? (settings?.net ?? const NetPolicy(connectMs: 10000)).merge(provider.net);
  try {
    final data = await getJson(
      withKeyInUrl(provider, joinUrl(provider.baseUrl, provider.modelsPath), apiKey),
      headers: authHeaders(provider, apiKey, settings: settings),
      timeout: Duration(milliseconds: policy.connectMs),
      cancel: cancel,
      secrets: requestSecrets,
    );
    connected = true;
    if (data is Map<String, dynamic>) {
      final error = streamErrorOf(data, secrets: requestSecrets);
      if (error != null) return fallback(error);
    }
    final raw = _pickModelArray(data);
    if (raw.isEmpty) {
      return fallback(const AiError(AiErrorKind.empty, 'The provider returned an empty model list'));
    }
    await warmCatalog();
    if (cancel?.cancelled ?? false) return fallback(const AiError(AiErrorKind.aborted, 'Stopped'));
    final models = raw
        .map((entry) => _toModelMeta(entry, provider.id, crossProvider: !provider.relay))
        .where((model) => model.id.trim().isNotEmpty)
        .toList();
    if (models.isEmpty) {
      return fallback(const AiError(AiErrorKind.empty, 'The provider returned an empty model list'));
    }
    return ModelListResult(models: mergeModels(provider, models), source: ModelSource.api, fetchedAt: now, connected: true);
  } catch (cause) {
    final error = toAiError(cause).redacted(requestSecrets);
    connected = connected || error.status >= 100;
    return fallback(error);
  }
}

List<Map<String, dynamic>> _pickModelArray(Object? data) {
  if (data is List) return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  if (data is Map) {
    for (final key in const ['data', 'models', 'result', 'items']) {
      final value = data[key];
      if (value is List) return value.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
  }
  return const [];
}

ModelMeta _toModelMeta(Map<String, dynamic> entry, String providerId, {bool crossProvider = true}) {
  final id = entry['id'] as String? ?? entry['name'] as String? ?? '';
  final top = entry['top_provider'] is Map ? (entry['top_provider'] as Map).cast<String, dynamic>() : null;
  final meta = entry['metadata'] is Map ? (entry['metadata'] as Map).cast<String, dynamic>() : null;
  final metaLimit = meta?['limit'] is Map ? (meta!['limit'] as Map).cast<String, dynamic>() : null;
  final metaModalities = meta?['modalities'] is Map ? (meta!['modalities'] as Map).cast<String, dynamic>() : null;
  final arch = entry['architecture'] is Map ? (entry['architecture'] as Map).cast<String, dynamic>() : null;
  int? asNum(Object? v) => (v as num?)?.toInt();
  // The relay's /models already ships the usable window for `auto` (and for
  // every free model), so every value here comes straight from the pull. No
  // hard-coded fallback: a zero stays zero and renders as unknown.
  final context = asNum(top?['context_length']) ??
      asNum(top?['context_window']) ??
      asNum(entry['context_length']) ??
      asNum(entry['context_window']) ??
      asNum(metaLimit?['context']) ??
      asNum(metaLimit?['input']) ??
      0;
  final maxOutput = asNum(entry['max_output_tokens']) ??
      asNum(entry['max_tokens']) ??
      asNum(top?['max_completion_tokens']) ??
      asNum(top?['max_output_tokens']) ??
      asNum(metaLimit?['output']) ??
      asNum(metaLimit?['max_output']) ??
      0;
  final caps = entry['capabilities'] is Map ? (entry['capabilities'] as Map).cast<String, dynamic>() : null;
  bool listHasImage(Object? v) {
    if (v is! List) return false;
    for (final e in v) {
      final s = e.toString().toLowerCase();
      if (s == 'image' || s == 'video') return true;
    }
    return false;
  }
  final vision = (caps?['attachment'] == true) ||
      (caps?['vision'] == true) ||
      listHasImage(arch?['input_modalities']) ||
      listHasImage(metaModalities?['input']);
  final reasoning = (caps?['reasoning'] == true) || (meta?['reasoning'] == true);
  final t2i = listHasImage(arch?['output_modalities']) || listHasImage(metaModalities?['output']);
  return enrich(
    ModelMeta(
      id: id,
      name: entry['display_name'] as String? ?? entry['name'] as String? ?? id,
      contextWindow: context,
      maxOutput: maxOutput,
      vision: vision,
      textToImage: t2i,
      reasoning: reasoning,
      source: ModelSource.api,
    ),
    providerId,
    crossProvider: crossProvider,
  );
}

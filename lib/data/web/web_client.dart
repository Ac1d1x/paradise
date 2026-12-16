import '../ai/errors.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'web_config.dart';
import 'web_html.dart';

class WebFetchResult {
  const WebFetchResult({
    required this.url,
    required this.title,
    required this.content,
    required this.source,
  });

  final String url;
  final String title;
  final String content;

  /// `'direct'` for local HTTP extraction, or `'exa'` for JS fallback.
  final String source;
}

class WebHttpResponse {
  const WebHttpResponse({
    required this.status,
    required this.body,
    this.contentType = '',
    this.finalUrl = '',
  });

  final int status;
  final String body;
  final String contentType;
  final String finalUrl;
}

typedef WebHttpGet = Future<WebHttpResponse> Function(
  Uri uri, {
  Map<String, String> headers,
});

typedef WebHttpPost = Future<WebHttpResponse> Function(
  Uri uri, {
  required Map<String, String> headers,
  required String body,
});

/// Standalone HTTP client powering `web_search` (Exa + Bing) and `web_fetch`
/// (direct readable extraction + optional Exa JS-page fallback).
class WebClient {
  WebClient({
    this.cancel,
    WebHttpGet? get,
    WebHttpPost? post,
    Future<List<InternetAddress>> Function(String host)? lookup,
  })  : _get = get,
        _post = post,
        _lookup = lookup;

  static final Uri exaMcpUri = Uri.parse('https://mcp.exa.ai/mcp');
  static const _timeout = Duration(seconds: 15);
  static const _maxBytes = 2 * 1024 * 1024;
  static const _maxRedirects = 5;
  static const _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36';

  final AiCancel? cancel;
  void _checkCancelled() {
    if (cancel?.cancelled == true) {
      throw const AiError(AiErrorKind.aborted, 'Stopped');
    }
  }

  final WebHttpGet? _get;
  final WebHttpPost? _post;
  final Future<List<InternetAddress>> Function(String host)? _lookup;

  Future<List<WebSearchHit>> search(
    String query, {
    required WebSearchEngine engine,
    int maxResults = 5,
  }) async {
    final q = query.trim();
    if (q.isEmpty) {
      throw const WebSearchException('Search query cannot be empty.');
    }
    final count = maxResults.clamp(1, 8);
    return switch (engine) {
      WebSearchEngine.exa => _searchExa(q, count),
      WebSearchEngine.bing => _searchBing(q, count),
    };
  }

  Future<List<WebSearchHit>> _searchExa(String query, int count) async {
    final rawText = await _callExaTool('web_search_exa', {
      'query': query,
      'objective': query,
      'numResults': count,
    });
    return parseExaSearchText(rawText, maxResults: count);
  }

  Future<List<WebSearchHit>> _searchBing(String query, int count) async {
    final uri = Uri.https('cn.bing.com', '/search', {
      'q': query,
      'count': '${count + 4}',
    });
    final res = await _httpGet(uri, headers: const {
      'User-Agent': _browserUa,
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
    });
    if (res.status < 200 || res.status >= 300) {
      throw WebSearchException('Bing search failed (HTTP ${res.status}).');
    }
    final hits = parseBingHtml(res.body, maxResults: count);
    if (hits.isEmpty) {
      throw const WebSearchException(
        'Bing returned no readable results (network may be rate-limited; try Exa).',
      );
    }
    return hits;
  }

  Future<WebFetchResult> fetch(
    String rawUrl, {
    bool jsFallback = true,
    int maxChars = 10000,
  }) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const WebSearchException(
        'Invalid URL: only http:// and https:// URLs are supported.',
      );
    }

    String? directErr;
    WebFetchResult? direct;
    try {
      final res = await _httpGet(uri,
          headers: const {
            'User-Agent': _browserUa,
            'Accept':
                'text/html,application/xhtml+xml,text/plain,text/markdown,application/json;q=0.9,*/*;q=0.5',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
          },
          guardSsrf: true);
      if (res.status >= 200 && res.status < 300) {
        final ct = res.contentType.toLowerCase();
        final finalUrl = res.finalUrl.isEmpty ? uri.toString() : res.finalUrl;
        if (ct.contains('text/plain') ||
            ct.contains('text/markdown') ||
            ct.contains('application/json')) {
          var body = res.body.trim();
          if (body.length > maxChars) {
            body =
                '${body.substring(0, maxChars).trimRight()}\n\n...(truncated)';
          }
          return WebFetchResult(
            url: finalUrl,
            title: '',
            content: body,
            source: 'direct',
          );
        }
        final extracted = extractReadableHtml(res.body, maxChars: maxChars);
        direct = WebFetchResult(
          url: finalUrl,
          title: extracted.title,
          content: extracted.markdown,
          source: 'direct',
        );
        if (extracted.markdown.length >= 160 || !jsFallback) {
          return direct;
        }
      } else {
        directErr = 'HTTP ${res.status}';
      }
    } catch (e) {
      _checkCancelled();
      if (e is WebSearchException) rethrow;
      directErr = '$e';
    }

    if (jsFallback) {
      try {
        final exaText = await _callExaTool('web_fetch_exa', {
          'urls': [uri.toString()],
          'maxCharacters': maxChars,
        });
        var trimmed = exaText.trim();
        if (trimmed.length > maxChars) {
          trimmed =
              '${trimmed.substring(0, maxChars).trimRight()}\n\n...(truncated)';
        }
        if (trimmed.isNotEmpty) {
          return WebFetchResult(
            url: uri.toString(),
            title: direct?.title ?? '',
            content: trimmed,
            source: 'exa',
          );
        }
      } catch (_) {
        _checkCancelled();
        // Fall back to whatever direct fetch returned if Exa is unreachable.
      }
    }

    if (direct != null && direct.content.isNotEmpty) return direct;
    throw WebSearchException(
      'Failed to fetch ${uri.host}${directErr == null ? '' : ' ($directErr)'}.',
    );
  }

  /// Calls a tool on Exa's keyless Streamable HTTP MCP endpoint.
  Future<String> _callExaTool(
      String toolName, Map<String, Object?> args) async {
    final payload = jsonEncode({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': {'name': toolName, 'arguments': args},
    });
    final res = await _httpPost(
      exaMcpUri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json, text/event-stream',
        'User-Agent': 'Paradise-Client',
      },
      body: payload,
    );
    if (res.status < 200 || res.status >= 300) {
      throw WebSearchException('Exa request failed (HTTP ${res.status}).');
    }
    final rpc = _decodeMcpPayload(res.body);
    if (rpc == null) {
      throw const WebSearchException('Exa returned an unreadable response.');
    }
    if (rpc['error'] is Map) {
      final msg = '${(rpc['error'] as Map)['message'] ?? rpc['error']}';
      throw WebSearchException('Exa error: $msg');
    }
    final result = rpc['result'];
    if (result is! Map) {
      throw const WebSearchException('Exa returned an empty result.');
    }
    if (result['isError'] == true) {
      final errText = _extractContentText(result['content']);
      throw WebSearchException(
        errText.isEmpty ? 'Exa tool returned an error.' : 'Exa: $errText',
      );
    }
    return _extractContentText(result['content']);
  }

  static Map<String, dynamic>? _decodeMcpPayload(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        return decoded is Map<String, dynamic> ? decoded : null;
      } on FormatException {
        return null;
      }
    }
    // Streamable HTTP SSE format (`event: message\ndata: {...}\n\n`).
    Map<String, dynamic>? last;
    for (final line in trimmed.split('\n')) {
      final l = line.trim();
      if (!l.startsWith('data:')) continue;
      final jsonPart = l.substring(5).trim();
      if (jsonPart.isEmpty || jsonPart == '[DONE]') continue;
      try {
        final decoded = jsonDecode(jsonPart);
        if (decoded is Map<String, dynamic>) last = decoded;
      } catch (_) {}
    }
    return last;
  }

  static String _extractContentText(Object? content) {
    if (content is! List) return '';
    final buf = <String>[];
    for (final item in content) {
      if (item is Map && item['type'] == 'text' && item['text'] is String) {
        buf.add(item['text'] as String);
      }
    }
    return buf.join('\n').trim();
  }

  /// Parses Exa `web_search_exa` text output (Title / URL / Text blocks) into
  /// clean [WebSearchHit] items, falling back gracefully if Exa changes layout.
  static List<WebSearchHit> parseExaSearchText(
    String raw, {
    int maxResults = 5,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final hits = <WebSearchHit>[];
    final blocks = trimmed.split(RegExp(r'\n(?=Title:\s*)'));
    for (final block in blocks) {
      if (hits.length >= maxResults) break;
      final titleM =
          RegExp(r'^Title:\s*(.+)$', multiLine: true).firstMatch(block);
      final urlM = RegExp(r'^URL:\s*(\S+)$', multiLine: true).firstMatch(block);
      if (titleM == null && urlM == null) continue;
      final textM =
          RegExp(r'(?:Highlights|Text):\s*([\s\S]*)$').firstMatch(block);
      var snippet =
          (textM?.group(1) ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (snippet.length > 360) snippet = '${snippet.substring(0, 360)}…';
      hits.add(WebSearchHit(
        title: (titleM?.group(1) ?? urlM?.group(1) ?? '').trim(),
        url: (urlM?.group(1) ?? '').trim(),
        snippet: snippet,
      ));
    }
    if (hits.isNotEmpty) return hits;
    // Fallback if Exa returned free-form summary text.
    final fallbackSnippet =
        trimmed.length > 1200 ? '${trimmed.substring(0, 1200)}…' : trimmed;
    return [
      WebSearchHit(title: 'Exa Search', url: '', snippet: fallbackSnippet)
    ];
  }

  Future<List<InternetAddress>> _assertPublicHost(String host) async {
    if (isBlockedHost(host)) {
      throw WebSearchException('Blocked local or private host: $host');
    }
    _checkCancelled();
    if (_get != null && _lookup == null) return const [];
    final resolve = _lookup ?? InternetAddress.lookup;
    try {
      final addrs = await resolve(host).timeout(const Duration(seconds: 5));
      if (addrs.isEmpty) throw WebSearchException('No addresses for $host');
      for (final addr in addrs) {
        if (isBlockedAddress(addr)) {
          throw WebSearchException('Blocked private network address for $host');
        }
      }
      return addrs;
    } on WebSearchException {
      rethrow;
    } catch (_) {
      throw WebSearchException('Cannot resolve $host');
    }
  }

  Future<WebHttpResponse> _httpGet(
    Uri uri, {
    required Map<String, String> headers,
    bool guardSsrf = false,
  }) async {
    _checkCancelled();
    if (_get != null) {
      if (guardSsrf) await _assertPublicHost(uri.host);
      return _get(uri, headers: headers);
    }
    return _publicGet(
        uri,
        headers,
        (resp, current) async => WebHttpResponse(
            status: resp.statusCode,
            body: await _readBounded(resp),
            contentType: resp.headers.contentType?.mimeType ?? '',
            finalUrl: current.toString()));
  }

  Future<Uint8List> download(Uri uri, {required int maxBytes}) =>
      _publicGet(uri, const {}, (resp, _) async {
        if (resp.statusCode != 200) {
          throw AiError(
              AiErrorKind.network, 'Image download failed', resp.statusCode);
        }
        if (resp.contentLength > maxBytes) {
          throw const WebSearchException('Image too large');
        }
        return collectBytes(resp.timeout(_timeout), maxBytes);
      });

  static Future<Uint8List> collectBytes(
      Stream<List<int>> stream, int limit) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > limit) {
        throw const WebSearchException('Image too large');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<T> _publicGet<T>(Uri uri, Map<String, String> headers,
      Future<T> Function(HttpClientResponse, Uri) consume) async {
    var current = uri;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      _checkCancelled();
      if (!current.hasAuthority ||
          !const {'http', 'https'}.contains(current.scheme) ||
          current.userInfo.isNotEmpty) {
        throw const WebSearchException('Invalid public HTTP URL');
      }
      final addresses = await _assertPublicHost(current.host);
      _checkCancelled();
      // Keep the original hostname for Host and TLS, connect only to an
      // address from the checked answer. Each redirect gets a new client.
      final client = HttpClient()
        ..connectionTimeout = _timeout
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory =
            (url, _, __) => Socket.startConnect(addresses.first, url.port);
      void abort() => client.close(force: true);
      cancel?.addListener(abort);
      try {
        final req = await client.getUrl(current).timeout(_timeout);
        req.followRedirects = false;
        headers.forEach(req.headers.set);
        final resp = await req.close().timeout(_timeout);
        final location = resp.headers.value(HttpHeaders.locationHeader);
        if (resp.isRedirect && location != null) {
          current = current.resolve(location);
          continue;
        }
        return await consume(resp, current)
            .timeout(const Duration(seconds: 60));
      } catch (_) {
        _checkCancelled();
        rethrow;
      } finally {
        cancel?.removeListener(abort);
        abort();
      }
    }
    throw const WebSearchException('Too many redirects.');
  }

  Future<WebHttpResponse> _httpPost(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) async {
    _checkCancelled();
    if (_post != null) return _post(uri, headers: headers, body: body);
    final client = HttpClient()..connectionTimeout = _timeout;
    void abort() => client.close(force: true);
    cancel?.addListener(abort);
    try {
      final req = await client.postUrl(uri).timeout(_timeout);
      headers.forEach(req.headers.set);
      req.add(utf8.encode(body));
      final resp = await req.close().timeout(_timeout);
      final text = await _readBounded(resp);
      return WebHttpResponse(
        status: resp.statusCode,
        body: text,
        contentType: resp.headers.contentType?.mimeType ?? '',
        finalUrl: uri.toString(),
      );
    } catch (_) {
      _checkCancelled();
      rethrow;
    } finally {
      cancel?.removeListener(abort);
      abort();
    }
  }

  static Future<String> _readBounded(HttpClientResponse resp) async {
    final chunks = <int>[];
    await for (final part in resp.timeout(_timeout)) {
      final remaining = _maxBytes - chunks.length;
      if (remaining <= 0) break;
      if (part.length <= remaining) {
        chunks.addAll(part);
      } else {
        chunks.addAll(part.sublist(0, remaining));
        break;
      }
    }
    return utf8.decode(chunks, allowMalformed: true);
  }
}

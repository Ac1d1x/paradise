import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import '../ai/errors.dart';

// MCP over the Streamable HTTP transport (JSON-RPC 2.0 over POST). A server
// answers either with a plain JSON body or with a short text/event-stream that
// carries the response as an SSE "message" event, both are read here. Stdio
// servers cannot run inside an Android app, so only URL servers are listed.

class McpServerConfig {
  McpServerConfig(
      {required this.id,
      required this.name,
      required this.url,
      Map<String, String>? headers,
      this.enabled = true})
      : headers = headers ?? {};
  final String id;
  String name;
  String url;
  final Map<String, String> headers;
  bool enabled;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'headers': headers,
        'enabled': enabled
      };
  factory McpServerConfig.fromJson(Map<String, dynamic> j) => McpServerConfig(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        url: j['url'] as String? ?? '',
        headers: {
          for (final e in ((j['headers'] as Map?) ?? const {}).entries)
            '${e.key}': '${e.value}'
        },
        enabled: j['enabled'] as bool? ?? true,
      );
}

class McpTool {
  McpTool(
      {required this.serverId,
      required this.serverName,
      required this.name,
      required this.description,
      required this.schema});
  final String serverId;
  final String serverName;
  final String name;
  final String description;
  final Map<String, dynamic> schema;

  /// the name the model sees, unique across servers
  String get key =>
      'mcp_${serverId}_$name'.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
}

class McpException implements Exception {
  McpException(this.message, {this.statusCode});
  final int? statusCode;
  final String message;
  @override
  String toString() => message;
}

class McpClient {
  McpClient(this.config);
  final McpServerConfig config;
  String? _session;
  var _id = 0;
  var _ready = false;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json, text/event-stream',
        if (_session != null) 'Mcp-Session-Id': _session!,
        ...config.headers,
      };

  static final _http = http.Client();
  static const _maxBytes = 4 * 1024 * 1024;
  Future<void>? _connecting;

  String _safe(Object error) {
    final uri = Uri.tryParse(config.url);
    final message = redactSecrets('$error', [
      ...config.headers.values,
      for (final value in config.headers.values) value.split(' ').last,
      if (uri != null) ...uri.queryParameters.values,
      if (_session != null) _session!,
    ]);
    return String.fromCharCodes(message.runes.take(400));
  }

  Future<Map<String, dynamic>> _post(String method, AiCancel? cancel,
      [Map<String, dynamic>? params]) async {
    if (cancel?.cancelled == true) throw cancel!;
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    cancel?.addListener(stop);
    final notification = method == 'notifications/initialized';
    final id = ++_id;
    try {
      final req = http.AbortableRequest('POST', Uri.parse(config.url),
          abortTrigger: abort.future)
        ..headers.addAll(_headers)
        ..body = jsonEncode({
          'jsonrpc': '2.0',
          if (!notification) 'id': id,
          'method': method,
          if (params != null) 'params': params
        });
      final res = await _http.send(req).timeout(const Duration(seconds: 30));
      if (res.statusCode == 404) {
        throw McpException('HTTP 404', statusCode: 404);
      }
      if (res.statusCode < 300 && notification) return {};
      if (method == 'initialize') _session = res.headers['mcp-session-id'];
      final sse = res.statusCode < 300 &&
          (res.headers['content-type'] ?? '').contains('text/event-stream');
      var received = 0;
      final stream = res.stream.map((chunk) {
        received += chunk.length;
        if (received > _maxBytes) throw McpException('MCP response too large');
        return chunk;
      }).transform(const Utf8Decoder(allowMalformed: true));
      Future<Object?> decode() async {
        if (sse) {
          final data = <String>[];
          await for (final line in stream.transform(const LineSplitter())) {
            if (line.startsWith('data:')) {
              data.add(line.substring(5).trimLeft());
            }
            if (line.isNotEmpty || data.isEmpty) continue;
            final event = jsonDecode(data.join('\n'));
            if (event is Map && event['id'] == id) return event;
            data.clear();
          }
          if (data.isNotEmpty) return jsonDecode(data.join('\n'));
          return null;
        }
        final text = await stream.join();
        if (res.statusCode >= 300) {
          throw McpException('HTTP ${res.statusCode}: ${_safe(text)}',
              statusCode: res.statusCode);
        }
        return jsonDecode(text);
      }

      final response = await decode().timeout(const Duration(seconds: 30));
      if (response is! Map || response['id'] != id) {
        throw McpException('Invalid response to $method');
      }
      final error = response['error'];
      if (error != null) {
        final detail = error is Map ? error['message'] ?? error : error;
        throw McpException(_safe(detail));
      }
      final result = response['result'];
      if (result is! Map) throw McpException('Missing result for $method');
      return Map<String, dynamic>.from(result);
    } catch (error) {
      if (cancel?.cancelled == true) throw cancel!;
      if (error is McpException) rethrow;
      throw McpException(_safe(error));
    } finally {
      cancel?.removeListener(stop);
      stop();
    }
  }

  Future<void> connect({AiCancel? cancel}) async {
    if (_ready) return;
    final job = _connecting ??= _initialize(cancel);
    try {
      await job;
    } finally {
      if (identical(_connecting, job)) _connecting = null;
    }
  }

  Future<void> _initialize(AiCancel? cancel) async {
    _session = null;
    await _post('initialize', cancel, {
      'protocolVersion': '2025-03-26',
      'capabilities': <String, dynamic>{},
      'clientInfo': {'name': 'lib3', 'version': '1.0.0'},
    });
    await _post('notifications/initialized', cancel);
    _ready = true;
  }

  Future<Map<String, dynamic>> _rpc(String method, AiCancel? cancel,
      [Map<String, dynamic>? params]) async {
    await connect(cancel: cancel);
    final session = _session;
    try {
      return await _post(method, cancel, params);
    } on McpException catch (e) {
      if (e.statusCode != 404) rethrow;
      if (_session == session) _ready = false;
      await connect(cancel: cancel);
      return _post(method, cancel, params);
    }
  }

  Future<List<McpTool>> listTools({AiCancel? cancel}) async {
    final out = <McpTool>[];
    String? cursor;
    final seen = <String>{};
    for (var page = 0; page < 100; page++) {
      final r = await _rpc(
          'tools/list', cancel, cursor == null ? null : {'cursor': cursor});
      for (final t in (r['tools'] as List? ?? const [])) {
        final m = Map<String, dynamic>.from(t as Map);
        out.add(McpTool(
          serverId: config.id,
          serverName: config.name,
          name: m['name'] as String,
          description: m['description'] as String? ?? '',
          schema: m['inputSchema'] is Map
              ? Map<String, dynamic>.from(m['inputSchema'] as Map)
              : {'type': 'object', 'properties': <String, dynamic>{}},
        ));
      }
      cursor = r['nextCursor'] as String?;
      if (out.length > 5000) throw McpException('Too many tools');
      if (cursor == null || cursor.isEmpty) return out;
      if (!seen.add(cursor)) throw McpException('Repeated tools/list cursor');
    }
    throw McpException('Too many tools/list pages');
  }

  Future<String> callTool(String name, Map<String, dynamic> args,
      {AiCancel? cancel}) async {
    final r =
        await _rpc('tools/call', cancel, {'name': name, 'arguments': args});
    final parts = <String>[];
    for (final c in (r['content'] as List? ?? const [])) {
      final m = c as Map;
      if (m['type'] == 'text') {
        parts.add('${m['text']}');
      } else if (m['type'] == 'resource' && m['resource'] is Map) {
        parts.add(
            '${(m['resource'] as Map)['text'] ?? (m['resource'] as Map)['uri']}');
      } else {
        parts.add('[${m['type']} content]');
      }
    }
    final text = parts.join('\n');
    if (r['isError'] == true) {
      throw McpException(text.isEmpty ? 'tool reported an error' : _safe(text));
    }
    return text.isEmpty ? 'ok' : text;
  }
}

/// All configured servers and the tools they offered at the last refresh.
class McpHub {
  final Map<String, McpClient> _clients = {};
  final List<McpTool> tools = [];
  final Map<String, String> errors = {};
  Future<void>? _refreshJob;

  Future<void> refresh(List<McpServerConfig> servers,
      {AiCancel? cancel}) async {
    final running = _refreshJob;
    if (running != null) return running;
    final snapshot = [
      for (final s in servers)
        McpServerConfig(
          id: s.id,
          name: s.name,
          url: s.url,
          headers: Map<String, String>.of(s.headers),
          enabled: s.enabled,
        ),
    ];
    final job = _refreshSnapshot(snapshot, cancel);
    _refreshJob = job;
    try {
      await job;
    } finally {
      if (identical(_refreshJob, job)) _refreshJob = null;
    }
  }

  Future<void> _refreshSnapshot(
      List<McpServerConfig> servers, AiCancel? cancel) async {
    final nextClients = <String, McpClient>{};
    final nextTools = <McpTool>[];
    final nextErrors = <String, String>{};
    final enabled = servers.where((s) => s.enabled && s.url.trim().isNotEmpty);
    final results = await Future.wait(enabled.map((s) async {
      final client = McpClient(s);
      try {
        final discovered = await client.listTools(cancel: cancel);
        nextClients[s.id] = client;
        return discovered;
      } catch (e) {
        nextErrors[s.id] = client._safe(e);
        return const <McpTool>[];
      }
    }));
    if (cancel?.cancelled == true) return;
    nextTools.addAll(results.expand((list) => list));
    _clients
      ..clear()
      ..addAll(nextClients);
    tools
      ..clear()
      ..addAll(nextTools);
    errors
      ..clear()
      ..addAll(nextErrors);
  }

  Future<String> call(McpTool t, Map<String, dynamic> args, {AiCancel? cancel}) {
    final c = _clients[t.serverId];
    if (c == null) {
      throw McpException('server ${t.serverName} is not connected');
    }
    return c.callTool(t.name, args, cancel: cancel);
  }
}

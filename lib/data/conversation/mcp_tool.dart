import 'dart:convert';
import 'dart:math' show max;

import 'reply_tool.dart';
import 'schema_compactor.dart';
import 'tool_permission.dart';

/// One remotely discoverable MCP tool, stripped of the transport that owns it.
class McpToolEntry {
  const McpToolEntry({
    required this.key,
    required this.serverId,
    required this.serverName,
    required this.name,
    required this.description,
    required this.schema,
  });

  /// Unique name the model calls through the progressive `mcp` tool.
  final String key;
  final String serverId;
  final String serverName;
  final String name;
  final String description;
  final Map<String, dynamic> schema;
}

class McpServerSummary {
  const McpServerSummary({
    required this.id,
    required this.name,
    this.enabled = true,
    this.error,
  });

  final String id;
  final String name;
  final bool enabled;
  final String? error;
}

typedef McpCall = Future<String> Function(
    McpToolEntry entry, Map<String, dynamic> args);
typedef McpPermission = ToolPerm? Function(String tool,
    {required bool external});
typedef McpApproval = Future<bool> Function(
    String tool, Map<String, dynamic> args);

/// A stable, short catalogue of what the remote servers currently offer.
///
/// The summary is appended to the system prompt once per turn, so it has to
/// stay inside a 1 KB wire budget and keep its leading bytes stable: server
/// names first, then tool keys, and only then the descriptions, which are
/// shortened fairly until everything fits.
String buildMcpCatalogSummary(
  Iterable<McpServerSummary> servers,
  Iterable<McpToolEntry> tools, {
  int maxBytes = 1024,
}) {
  final serverList = servers.where((server) => server.enabled).toList();
  final toolList = tools.toList();
  if (serverList.isEmpty && toolList.isEmpty) return '';

  final counts = <String, int>{};
  for (final tool in toolList) {
    counts.update(tool.serverId, (value) => value + 1, ifAbsent: () => 1);
  }
  final names = [
    for (final server in serverList)
      '${server.name} (${counts[server.id] ?? 0})'
  ];
  final header = names.isEmpty ? '' : 'MCP servers: ${names.join(', ')}';
  final prefixes = [
    for (final tool in toolList) '${tool.key} [${tool.serverName}]: '
  ];
  final descriptions = [
    for (final tool in toolList) _firstSentence(tool.description)
  ];
  return _capCatalog(header, prefixes, descriptions, maxBytes);
}

/// The single progressive `mcp` tool, or null when no server has any tool.
///
/// The model discovers remotely callable tools through `list`, reads one
/// compacted schema through `inspect`, and invokes a single tool through
/// `call`. The per-tool permission gate is preserved on the `call` action:
/// the outer `mcp` wrapper is local, but every remote invocation still goes
/// through [permFor] and [askHandler] under the remote tool's own key.
HTool? progressiveMcpTool({
  required Iterable<McpServerSummary> Function() servers,
  required Iterable<McpToolEntry> Function() tools,
  required McpCall call,
  McpPermission? permFor,
  McpApproval? askHandler,
}) {
  if (tools().isEmpty) return null;

  return HTool(
    'mcp',
    'Discover and call tools hosted by the connected MCP servers through one '
        'progressive entry point. Use action "list" with an optional query or '
        'server to see what exists, action "inspect" with a tool key to read '
        'its compacted argument schema, and action "call" to run one tool. '
        'Remote calls keep their own permission rule.',
    {
      'action': {
        'type': 'string',
        'description': 'list, inspect or call.',
        'enum': ['list', 'inspect', 'call'],
      },
      'query': {
        'type': 'string',
        'description': 'Words to match against keys, names and descriptions.',
      },
      'server': {
        'type': 'string',
        'description': 'Only list tools from this server id or name.',
      },
      'limit': {
        'type': 'integer',
        'description': 'How many tools list may return, 1-50, default 12.',
      },
      'tool': {
        'type': 'string',
        'description': 'The tool key returned by list, for inspect or call.',
      },
      'arguments': {
        'type': 'object',
        'description': 'Arguments object passed to the remote tool.',
      },
    },
    (args) async {
      final action = (args['action'] ?? 'list').toString().trim().toLowerCase();
      final all = tools().toList();
      if (all.isEmpty) return 'No MCP tool is available right now.';
      switch (action) {
        case 'list':
          return _listTools(all, args);
        case 'inspect':
          final entry = _find(all, args);
          if (entry == null) {
            return 'Error: no MCP tool matches "${args['tool'] ?? ''}". Call '
                'action list first.';
          }
          return const JsonEncoder.withIndent('  ').convert({
            'tool': entry.key,
            'server': entry.serverName,
            'description': entry.description,
            'schema': compactToolSchema(entry.schema),
          });
        case 'call':
          final entry = _find(all, args);
          if (entry == null) {
            return 'Error: no MCP tool matches "${args['tool'] ?? ''}". Call '
                'action list first.';
          }
          final arguments = _arguments(args['arguments']);
          final permission =
              permFor?.call(entry.key, external: true) ?? ToolPerm.ask;
          if (permission == ToolPerm.deny) {
            return 'Permission denied: the user has forbidden the MCP tool '
                '"${entry.key}". Do not call it again.';
          }
          if (permission == ToolPerm.ask) {
            final approved = askHandler == null
                ? false
                : await askHandler(entry.key, arguments);
            if (!approved) {
              return 'The user did not approve the MCP tool "${entry.key}". '
                  'Do not retry it.';
            }
          }
          try {
            return await call(entry, arguments);
          } catch (error) {
            return 'Error: $error';
          }
        default:
          return 'Error: action must be list, inspect or call.';
      }
    },
    required: ['action'],
  );
}

String _listTools(List<McpToolEntry> all, Map<String, dynamic> args) {
  final query = '${args['query'] ?? ''}'.trim().toLowerCase();
  final server = '${args['server'] ?? ''}'.trim().toLowerCase();
  final terms = [
    for (final term in query.split(RegExp(r'\s+')))
      if (term.isNotEmpty) term
  ];
  final asked = args['limit'];
  final limit = (asked is num
          ? asked.toInt()
          : int.tryParse('${asked ?? ''}') ?? 12)
      .clamp(1, 50);
  final scored = <(McpToolEntry, int)>[];
  for (final entry in all) {
    if (server.isNotEmpty &&
        entry.serverId.toLowerCase() != server &&
        !entry.serverName.toLowerCase().contains(server)) {
      continue;
    }
    final score = _score(entry, terms);
    if (terms.isNotEmpty && score == 0) continue;
    scored.add((entry, score));
  }
  scored.sort((a, b) {
    final byScore = b.$2.compareTo(a.$2);
    return byScore != 0 ? byScore : a.$1.key.compareTo(b.$1.key);
  });
  if (scored.isEmpty) {
    return query.isEmpty
        ? 'No MCP tool matches that server filter.'
        : 'No MCP tool matches "$query".';
  }
  final lines = [
    for (final (entry, _) in scored.take(limit))
      '- ${entry.key} [${entry.serverName}]: ${_firstSentence(entry.description)}',
    if (scored.length > limit) '(${scored.length - limit} more not shown)',
  ];
  return _capLines(lines, 4096);
}

int _score(McpToolEntry entry, List<String> terms) {
  if (terms.isEmpty) return 1;
  final key = entry.key.toLowerCase();
  final name = entry.name.toLowerCase();
  final server = entry.serverName.toLowerCase();
  final description = entry.description.toLowerCase();
  var score = 0;
  for (final term in terms) {
    if (key.contains(term)) {
      score += 6;
    } else if (name.contains(term)) {
      score += 5;
    } else if (server.contains(term)) {
      score += 3;
    } else if (description.contains(term)) {
      score += 1;
    }
  }
  return score;
}

McpToolEntry? _find(List<McpToolEntry> all, Map<String, dynamic> args) {
  final wanted = '${args['tool'] ?? ''}'.trim();
  if (wanted.isEmpty) return null;
  for (final entry in all) {
    if (entry.key == wanted || entry.name == wanted) return entry;
  }
  final lower = wanted.toLowerCase();
  for (final entry in all) {
    if (entry.key.toLowerCase() == lower ||
        entry.name.toLowerCase() == lower) {
      return entry;
    }
  }
  return null;
}

Map<String, dynamic> _arguments(Object? raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
  }
  return <String, dynamic>{};
}

String _firstSentence(String raw) {
  final flat = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (flat.isEmpty) return '(no description)';
  final cut = flat.indexOf('. ');
  final sentence = cut >= 0 ? flat.substring(0, cut + 1) : flat;
  return sentence.length <= 160 ? sentence : sentence.substring(0, 160);
}

/// Keeps [header] and every kept tool prefix intact, shortening only the
/// descriptions fairly and then dropping whole trailing rows once there is no
/// description left to give. A 120-tool server therefore still opens with its
/// name instead of a half-cut "MCP servers:" line.
String _capCatalog(
  String header,
  List<String> prefixes,
  List<String> descriptions,
  int maxBytes,
) {
  var count = prefixes.length;
  String joined() => [
        if (header.isNotEmpty) header,
        for (var i = 0; i < count; i++) '- ${prefixes[i]}${descriptions[i]}',
      ].join('\n');

  var guard = 0;
  while (utf8.encode(joined()).length > maxBytes && count > 0 && guard++ < 512) {
    final excess = utf8.encode(joined()).length - maxBytes;
    final share = max(1, (excess / count).ceil() + 1);
    var changed = false;
    for (var i = 0; i < count; i++) {
      final description = descriptions[i];
      if (description.isEmpty) continue;
      descriptions[i] = description.length <= share
          ? ''
          : description.substring(0, description.length - share);
      changed = true;
    }
    if (!changed) count--;
  }
  var out = joined();
  while (utf8.encode(out).length > maxBytes && out.isNotEmpty) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

String _capLines(List<String> lines, int maxBytes) {
  String joined() => lines.join('\n');
  if (utf8.encode(joined()).length <= maxBytes) return joined();
  var guard = 0;
  while (utf8.encode(joined()).length > maxBytes && guard++ < 64) {
    final excess = utf8.encode(joined()).length - maxBytes;
    final share = max(1, (excess / max(1, lines.length)).ceil() + 1);
    var changed = false;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].length <= 12) continue;
      final keep = max(12, lines[i].length - share);
      if (keep >= lines[i].length) continue;
      lines[i] = lines[i].substring(0, keep);
      changed = true;
    }
    if (!changed) break;
  }
  var out = joined();
  while (utf8.encode(out).length > maxBytes && out.isNotEmpty) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

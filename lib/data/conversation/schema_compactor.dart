import 'dart:convert';

/// Byte budget Codex uses for one tool schema sent over the wire.
const int kDefaultToolSchemaByteLimit = 5000;

/// Lossy JSON-Schema compaction for tool definitions.
///
/// MCP servers routinely advertise enormous schemas. A schema below [maxBytes]
/// is returned untouched; above it the four Codex passes run in order:
///
/// 1. recursively drop every child `description`;
/// 2. inline local `$ref` targets and delete `$defs` / `definitions`;
/// 3. fold complex objects nested three levels deep or more into `{}`;
/// 4. fold any node carrying `anyOf`, `oneOf` or `allOf` into `{}`.
///
/// The result is deliberately smaller rather than exact: a model that asks
/// `inspect` for the real schema still gets the same lossy shape the wire
/// would have carried anyway.
Map<String, dynamic> compactToolSchema(
  Map<String, dynamic> schema, {
  int maxBytes = kDefaultToolSchemaByteLimit,
}) {
  if (_utf8Size(schema) <= maxBytes) return schema;
  final stripped = _stripDescriptions(_copyValue(schema));
  final expanded = _expandLocalRefs(stripped as Map<String, dynamic>);
  final folded = _foldDeepObjects(expanded) as Map<String, dynamic>;
  return _foldCombinators(folded) as Map<String, dynamic>;
}

int _utf8Size(Object? value) => utf8.encode(jsonEncode(value)).length;

dynamic _copyValue(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries) '${entry.key}': _copyValue(entry.value)
    };
  }
  if (value is List) return [for (final item in value) _copyValue(item)];
  return value;
}

dynamic _stripDescriptions(dynamic value) {
  if (value is Map) {
    final out = <String, dynamic>{};
    for (final entry in value.entries) {
      final key = '${entry.key}';
      if (key == 'description') continue;
      out[key] = _stripDescriptions(entry.value);
    }
    return out;
  }
  if (value is List) {
    return [for (final item in value) _stripDescriptions(item)];
  }
  return value;
}

Map<String, dynamic> _expandLocalRefs(Map<String, dynamic> root) {
  final defs = <String, dynamic>{};
  for (final field in const ['\$defs', 'definitions']) {
    final raw = root[field];
    if (raw is! Map) continue;
    for (final entry in raw.entries) {
      defs['${entry.key}'] = _copyValue(entry.value);
    }
  }

  dynamic resolve(dynamic node, Set<String> stack) {
    if (node is List) {
      return [for (final item in node) resolve(item, stack)];
    }
    if (node is! Map) return node;
    final ref = node['\$ref'];
    if (ref is String && ref.startsWith('#/')) {
      final name = ref.split('/').last;
      final target = defs[name];
      if (target == null || stack.contains(name)) return <String, dynamic>{};
      return resolve(_copyValue(target), {...stack, name});
    }
    final out = <String, dynamic>{};
    for (final entry in node.entries) {
      final key = '${entry.key}';
      if (key == '\$defs' || key == 'definitions') continue;
      out[key] = resolve(entry.value, stack);
    }
    return out;
  }

  final result = resolve(root, <String>{});
  return result is Map<String, dynamic> ? result : <String, dynamic>{};
}

dynamic _foldDeepObjects(dynamic node, [int depth = 0]) {
  if (node is Map) {
    if (depth >= 3 && _isComplexObject(node)) return <String, dynamic>{};
    return <String, dynamic>{
      for (final entry in node.entries)
        '${entry.key}': _foldDeepObjects(entry.value, depth + 1)
    };
  }
  if (node is List) {
    return [for (final item in node) _foldDeepObjects(item, depth + 1)];
  }
  return node;
}

bool _isComplexObject(Map node) =>
    node['type'] == 'object' ||
    node.containsKey('properties') ||
    node.containsKey('items');

dynamic _foldCombinators(dynamic node) {
  if (node is Map) {
    if (node.containsKey('anyOf') ||
        node.containsKey('oneOf') ||
        node.containsKey('allOf')) {
      return <String, dynamic>{};
    }
    return <String, dynamic>{
      for (final entry in node.entries)
        '${entry.key}': _foldCombinators(entry.value)
    };
  }
  if (node is List) {
    return [for (final item in node) _foldCombinators(item)];
  }
  return node;
}

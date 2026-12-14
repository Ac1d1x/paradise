import 'dart:convert';

import 'content.dart';
import 'provider_types.dart';

// Native tool calling for the three wire protocols Paradise speaks. The shape of
// a call differs per vendor, so every protocol gets a request side (history to
// wire messages, tool list to wire tools) and a stream side (events to calls).
// The stream side is stateful because OpenAI and Anthropic dribble the JSON
// arguments across many events.

/// What the model is told about one callable tool. `parameters` is a JSON
/// schema object kept to type / properties / required so every protocol can
/// accept it.
class ToolSpec {
  const ToolSpec(
      {required this.name,
      required this.description,
      required this.parameters});
  final String name;
  final String description;
  final Map<String, dynamic> parameters;
}

/// Builds a root-level tool schema from either a plain property map or a full
/// schema. A full schema is passed by workspace tools; wrapping it again was
/// the double-nesting bug that strict providers rejected with HTTP 400.
Map<String, dynamic> normalizeToolParameters(
    Map<String, dynamic> props, List<String> required) {
  final isRoot = props['type'] == 'object' && props['properties'] is Map;
  final schema = isRoot
      ? Map<String, dynamic>.from(props)
      : <String, dynamic>{
          'type': 'object',
          'properties': Map<String, dynamic>.from(props),
          if (required.isNotEmpty) 'required': [...required],
        };
  if (isRoot && required.isNotEmpty) schema['required'] = [...required];
  final properties = schema['properties'];
  if (schema['type'] != 'object' || properties is! Map) {
    throw StateError('tool parameters must be a root object schema');
  }
  if (properties['type'] == 'object' && properties['properties'] is Map) {
    // Heal a schema that was already wrapped once by a caller.
    final nested = Map<String, dynamic>.from(properties);
    schema['properties'] =
        Map<String, dynamic>.from(nested['properties'] as Map);
    final nestedRequired = nested['required'];
    if (nestedRequired is List && nestedRequired.isNotEmpty) {
      schema['required'] = [for (final field in nestedRequired) '$field'];
    }
  }
  return schema;
}

Map<String, dynamic> _args(String raw) {
  if (raw.trim().isEmpty) return {};
  try {
    final v = jsonDecode(raw);
    if (v is Map) return Map<String, dynamic>.from(v);
  } catch (_) {}
  return {};
}

// ---------------------------------------------------------------- requests

List<Map<String, dynamic>> openAiTools(List<ToolSpec> tools) => [
      for (final t in tools)
        {
          'type': 'function',
          'function': {
            'name': t.name,
            'description': t.description,
            'parameters': t.parameters
          }
        },
    ];

List<Map<String, dynamic>> responsesTools(List<ToolSpec> tools) => [
      for (final t in tools)
        {
          'type': 'function',
          'name': t.name,
          'description': t.description,
          'parameters': t.parameters
        },
    ];

List<Map<String, dynamic>> anthropicTools(List<ToolSpec> tools,
        {Map<String, dynamic>? cacheControl}) =>
    [
      for (final (index, t) in tools.indexed)
        {
          'name': t.name,
          'description': t.description,
          'input_schema': t.parameters,
          if (cacheControl != null && index == tools.length - 1)
            'cache_control': cacheControl,
        },
    ];

List<Map<String, dynamic>> _openAiParts(
        List<ContentPart> parts, String imageType) =>
    [
      for (final part in parts)
        if (part is TextPart)
          {'type': 'text', 'text': part.text}
        else if (part is ImagePart)
          {
            'type': imageType,
            'image_url': {'url': 'data:${part.mime};base64,${part.data}'},
          },
    ];

String _text(List<ContentPart> parts) =>
    parts.whereType<TextPart>().map((p) => p.text).join('\n');

String _reasoningText(
  List<ContentPart> parts,
  ProviderKind? kind,
  String? providerId,
  String? modelId,
) =>
    parts
        .whereType<ReasoningPart>()
        .where((part) =>
            kind == null ||
            (providerId == null && modelId == null) ||
            part.belongsTo(kind, providerId ?? '', modelId ?? ''))
        .map((part) => part.text)
        .where((text) => text.isNotEmpty)
        .join('\n');

/// Chat completions messages. Tool results become their own `tool` role rows
/// and an assistant turn that called tools carries `tool_calls`.
List<Map<String, dynamic>> openAiMessages(
  String system,
  List<ChatTurnLike> turns, {
  String imageType = 'image_url',
  String instructionRole = 'system',
  bool requiresReasoningContent = false,
  ProviderKind? targetKind,
  String? targetProviderId,
  String? targetModelId,
}) {
  final out = <Map<String, dynamic>>[
    {'role': instructionRole, 'content': system},
  ];
  for (final t in turns) {
    final results = t.content.whereType<ToolResultPart>().toList();
    final calls = t.content.whereType<ToolCallPart>().toList();
    if (results.isNotEmpty) {
      for (final r in results) {
        out.add(
            {'role': 'tool', 'tool_call_id': r.callId, 'content': r.result});
      }
      continue;
    }
    if (calls.isNotEmpty) {
      final text = _text(t.content);
      final reasoning = _reasoningText(
          t.content, targetKind, targetProviderId, targetModelId);
      out.add({
        'role': 'assistant',
        'content': text.isEmpty ? null : text,
        if (reasoning.isNotEmpty || requiresReasoningContent)
          'reasoning_content': reasoning,
        'tool_calls': [
          for (final c in calls)
            {
              'id': c.id,
              'type': 'function',
              'function': {'name': c.name, 'arguments': jsonEncode(c.args)}
            },
        ],
      });
      continue;
    }
    if (t.role == 'assistant') {
      final text = _text(t.content);
      final reasoning = _reasoningText(
          t.content, targetKind, targetProviderId, targetModelId);
      if (text.trim().isEmpty && reasoning.isEmpty && !requiresReasoningContent)
        continue;
      out.add({
        'role': 'assistant',
        'content': text.isEmpty ? null : text,
        if (reasoning.isNotEmpty || requiresReasoningContent)
          'reasoning_content': reasoning,
      });
      continue;
    }
    final content = _openAiParts(t.content, imageType);
    if (content.isEmpty) continue;
    out.add({'role': t.role, 'content': content});
  }
  return out;
}

/// Responses API input items.
List<Map<String, dynamic>> responsesInput(
  List<ChatTurnLike> turns, {
  bool supportsToolImages = false,
  ProviderKind? targetKind,
  String? targetProviderId,
  String? targetModelId,
}) {
  final out = <Map<String, dynamic>>[];
  for (final turn in turns) {
    final assistant = turn.role == 'assistant';
    final parts = <Map<String, dynamic>>[];

    void flushMessage() {
      if (parts.isEmpty) return;
      out.add({
        'role': turn.role,
        'content': [...parts]
      });
      parts.clear();
    }

    for (final part in turn.content) {
      switch (part) {
        case TextPart():
          parts.add({
            'type': assistant ? 'output_text' : 'input_text',
            'text': part.text
          });
        case ImagePart():
          parts.add({
            'type': 'input_image',
            'image_url': 'data:${part.mime};base64,${part.data}'
          });
        case ReasoningPart():
          if (targetKind != ProviderKind.openaiResponses ||
              part.encrypted == null ||
              part.encrypted!.isEmpty ||
              !part.belongsTo(
                  targetKind!, targetProviderId ?? '', targetModelId ?? '')) {
            break;
          }
          flushMessage();
          out.add({
            'type': 'reasoning',
            if (part.itemId != null && part.itemId!.isNotEmpty)
              'id': part.itemId,
            'encrypted_content': part.encrypted,
            if (part.text.isNotEmpty)
              'summary': [
                {'type': 'summary_text', 'text': part.text}
              ],
          });
        case ToolCallPart():
          flushMessage();
          out.add({
            'type': 'function_call',
            'call_id': part.id,
            'name': part.name,
            'arguments': jsonEncode(part.args)
          });
        case ToolResultPart():
          flushMessage();
          final imageOutput = supportsToolImages && part.images.isNotEmpty;
          final output = imageOutput
              ? <Map<String, dynamic>>[
                  {
                    'type': 'input_text',
                    'text': part.result.isEmpty ? '(no tool output)' : part.result,
                  },
                  for (final image in part.images)
                    {
                      'type': 'input_image',
                      'detail': 'auto',
                      'image_url': 'data:${image.mime};base64,${image.data}'
                    },
                ]
              : (part.result.isEmpty ? '(no tool output)' : part.result);
          out.add({
            'type': 'function_call_output',
            'call_id': part.callId,
            'output': output
          });
        case VideoPart():
          break;
      }
    }
    flushMessage();
  }
  return out;
}

List<Map<String, dynamic>> anthropicMessages(
  List<ChatTurnLike> turns, {
  bool supportsToolImages = false,
  Map<String, dynamic>? cacheControl,
  ProviderKind? targetKind,
  String? targetProviderId,
  String? targetModelId,
}) {
  final out = <Map<String, dynamic>>[];
  final ephemeralBlocks = <Map<String, dynamic>, bool>{};

  void append(String role, List<Map<String, dynamic>> blocks) {
    if (blocks.isEmpty) return;
    if (out.isNotEmpty && out.last['role'] == role) {
      (out.last['content'] as List<Map<String, dynamic>>).addAll(blocks);
      return;
    }
    out.add({'role': role, 'content': blocks});
  }

  for (final t in turns) {
    final blocks = <Map<String, dynamic>>[];
    for (final p in t.content) {
      if (p is TextPart) {
        if (p.text.isNotEmpty) {
          final block = <String, dynamic>{'type': 'text', 'text': p.text};
          if (p.ephemeral) ephemeralBlocks[block] = true;
          blocks.add(block);
        }
      } else if (p is ImagePart) {
        blocks.add({
          'type': 'image',
          'source': {'type': 'base64', 'media_type': p.mime, 'data': p.data},
        });
      } else if (p is ReasoningPart) {
        final same = targetKind == ProviderKind.anthropic &&
            p.belongsTo(
                targetKind!, targetProviderId ?? '', targetModelId ?? '');
        if (!same) continue;
        if (p.redacted != null && p.redacted!.isNotEmpty) {
          blocks.add({'type': 'redacted_thinking', 'data': p.redacted});
        } else if (p.signature != null && p.signature!.trim().isNotEmpty) {
          blocks.add({
            'type': 'thinking',
            'thinking': p.text,
            'signature': p.signature
          });
        }
      } else if (p is ToolCallPart) {
        blocks.add(
            {'type': 'tool_use', 'id': p.id, 'name': p.name, 'input': p.args});
      } else if (p is ToolResultPart) {
        final withImages = supportsToolImages && p.images.isNotEmpty;
        final content = withImages
            ? <Map<String, dynamic>>[
                {
                  'type': 'text',
                  'text': p.result.isEmpty ? '(no tool output)' : p.result,
                },
                for (final image in p.images)
                  {
                    'type': 'image',
                    'source': {
                      'type': 'base64',
                      'media_type': image.mime,
                      'data': image.data
                    }
                  },
              ]
            : (p.result.isEmpty ? '(no tool output)' : p.result);
        blocks.add(<String, dynamic>{
          'type': 'tool_result',
          'tool_use_id': p.callId,
          'content': content,
          if (p.isError) 'is_error': true
        });
      }
    }
    append(t.role == 'assistant' ? 'assistant' : 'user', blocks);
  }
  if (cacheControl != null) {
    Map<String, dynamic>? stableAnchor;
    // The stable anchor is the newest real user text. A turn-local tail
    // (world lore, live context) sits behind it and disappears next turn, so
    // marking that tail would guarantee a cache miss.
    for (var i = out.length - 1; i >= 0; i--) {
      if (out[i]['role'] != 'user') continue;
      final blocks = out[i]['content'];
      if (blocks is! List) continue;
      for (var j = blocks.length - 1; j >= 0; j--) {
        final block = blocks[j];
        if (block is! Map<String, dynamic>) continue;
        if (ephemeralBlocks[block] == true) continue;
        if (block['type'] == 'tool_result') continue;
        stableAnchor = block;
        break;
      }
      if (stableAnchor != null) break;
    }
    // No user text at all (proactive-only turn): fall back to the newest
    // non-ephemeral historical block, such as the last assistant reply.
    if (stableAnchor == null) {
      for (var i = out.length - 1; i >= 0 && stableAnchor == null; i--) {
        final blocks = out[i]['content'];
        if (blocks is! List) continue;
        for (var j = blocks.length - 1; j >= 0; j--) {
          final block = blocks[j];
          if (block is! Map<String, dynamic>) continue;
          if (ephemeralBlocks[block] == true) continue;
          if (block['type'] == 'tool_result') continue;
          stableAnchor = block;
          break;
        }
      }
    }
    stableAnchor?['cache_control'] = cacheControl;

    // A tool-loop pass ends with a user turn carrying tool_result blocks.
    // Give that tail its own breakpoint so the next pass hits this pass's
    // tool call and result, while still staying under Anthropic's limit of
    // four breakpoints (tools + system + two message anchors).
    if (out.isNotEmpty && out.last['role'] == 'user') {
      final blocks = out.last['content'];
      if (blocks is List &&
          blocks.any((block) =>
              block is Map<String, dynamic> &&
              block['type'] == 'tool_result')) {
        final tail = blocks.last;
        if (tail is Map<String, dynamic> &&
            !identical(tail, stableAnchor)) {
          tail['cache_control'] = cacheControl;
        }
      }
    }
  }
  return out;
}

/// The two fields a wire converter needs from a turn. ChatTurn satisfies it
/// through the abstract interface, which keeps this file free of an import
/// cycle.
abstract class ChatTurnLike {
  String get role;
  List<ContentPart> get content;
}

// ------------------------------------------------------------------ stream

class _Partial {
  String id = '';
  String name = '';
  final StringBuffer args = StringBuffer();
}

/// Collects tool calls out of the raw event objects of any protocol. Feed every
/// parsed event, drain once the stream is over.
class ToolAccumulator {
  final Map<int, _Partial> _open = {};
  final List<ToolCallPart> _done = [];
  var _seq = 0;

  String _fallbackId() =>
      'call_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  void feedOpenAi(Map<String, dynamic> event) {
    final choices = event['choices'];
    if (choices is! List || choices.isEmpty) return;
    final delta = (choices.first as Map)['delta'];
    if (delta is! Map) return;
    final calls = delta['tool_calls'];
    if (calls is! List) return;
    for (final raw in calls) {
      if (raw is! Map) continue;
      final idx = (raw['index'] as num?)?.toInt() ?? 0;
      final partial = _open.putIfAbsent(idx, _Partial.new);
      final id = raw['id'];
      if (id is String && id.isNotEmpty) partial.id = id;
      final fn = raw['function'];
      if (fn is Map) {
        final name = fn['name'];
        if (name is String && name != partial.name) partial.name += name;
        final arguments = fn['arguments'];
        if (arguments is String) partial.args.write(arguments);
      }
    }
  }

  void feedResponses(Map<String, dynamic> event) {
    final type = event['type'];
    final index = (event['output_index'] as num?)?.toInt() ?? 0;
    if (type == 'response.output_item.added') {
      final item = event['item'];
      if (item is Map && item['type'] == 'function_call') {
        final p = _open.putIfAbsent(index, _Partial.new);
        p.id = (item['call_id'] as String?) ?? p.id;
        p.name = (item['name'] as String?) ?? p.name;
        final arguments = item['arguments'];
        if (arguments is String && arguments.isNotEmpty)
          p.args.write(arguments);
      }
      return;
    }
    if (type == 'response.function_call_arguments.delta') {
      final p = _open.putIfAbsent(index, _Partial.new);
      final delta = event['delta'];
      if (delta is String) p.args.write(delta);
      return;
    }
    if (type == 'response.output_item.done') {
      final item = event['item'];
      if (item is! Map || item['type'] != 'function_call') return;
      final p = _open.remove(index) ?? _Partial.new();
      final arguments = item['arguments'];
      if (arguments is String && arguments.isNotEmpty && p.args.isEmpty)
        p.args.write(arguments);
      _done.add(ToolCallPart(
        id: (item['call_id'] as String?) ??
            (p.id.isEmpty ? _fallbackId() : p.id),
        name: (item['name'] as String?) ?? p.name,
        args: _args(p.args.toString()),
      ));
    }
  }

  void feedAnthropic(Map<String, dynamic> event) {
    final type = event['type'];
    final idx = (event['index'] as num?)?.toInt() ?? 0;
    if (type == 'content_block_start') {
      final block = event['content_block'];
      if (block is Map && block['type'] == 'tool_use') {
        final p = _open.putIfAbsent(idx, _Partial.new);
        p.id = (block['id'] as String?) ?? '';
        p.name = (block['name'] as String?) ?? '';
      }
    } else if (type == 'content_block_delta') {
      final delta = event['delta'];
      final p = _open[idx];
      if (p != null && delta is Map && delta['type'] == 'input_json_delta') {
        p.args.write((delta['partial_json'] as String?) ?? '');
      }
    } else if (type == 'content_block_stop') {
      final p = _open.remove(idx);
      if (p != null)
        _done.add(ToolCallPart(
            id: p.id.isEmpty ? _fallbackId() : p.id,
            name: p.name,
            args: _args(p.args.toString())));
    }
  }

  /// Everything that finished, in the order the model asked for it.
  List<ToolCallPart> drain() {
    final keys = _open.keys.toList()..sort();
    for (final k in keys) {
      final p = _open[k]!;
      if (p.name.isEmpty) continue;
      _done.add(ToolCallPart(
          id: p.id.isEmpty ? _fallbackId() : p.id,
          name: p.name,
          args: _args(p.args.toString())));
    }
    _open.clear();
    final out = [..._done];
    _done.clear();
    return out;
  }
}

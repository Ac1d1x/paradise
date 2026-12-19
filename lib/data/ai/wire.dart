import 'dart:convert';

import 'content.dart';
import 'schema.dart';

class TokenUsage {
  const TokenUsage({
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cacheReadTokens = 0,
    this.cacheWriteTokens = 0,
  });

  final int inputTokens;
  final int outputTokens;
  final int cacheReadTokens;
  final int cacheWriteTokens;

  bool get isEmpty =>
      inputTokens == 0 &&
      outputTokens == 0 &&
      cacheReadTokens == 0 &&
      cacheWriteTokens == 0;

  TokenUsage merge(TokenUsage other) => TokenUsage(
        inputTokens: other.inputTokens > 0 ? other.inputTokens : inputTokens,
        outputTokens:
            other.outputTokens > 0 ? other.outputTokens : outputTokens,
        cacheReadTokens:
            other.cacheReadTokens > 0 ? other.cacheReadTokens : cacheReadTokens,
        cacheWriteTokens: other.cacheWriteTokens > 0
            ? other.cacheWriteTokens
            : cacheWriteTokens,
      );
}

class StreamChunk {
  const StreamChunk.text(this.delta)
      : reasoning = false,
        call = null,
        finishReason = null,
        reasoningIndex = 0,
        signature = null,
        encrypted = null,
        itemId = null,
        redacted = null,
        usage = null;

  const StreamChunk.reasoning(
    this.delta, {
    this.reasoningIndex = 0,
    this.signature,
    this.encrypted,
    this.itemId,
    this.redacted,
  })  : reasoning = true,
        call = null,
        usage = null,
        finishReason = null;

  const StreamChunk.tool(ToolCallPart this.call)
      : delta = '',
        reasoning = false,
        finishReason = null,
        reasoningIndex = 0,
        signature = null,
        encrypted = null,
        itemId = null,
        redacted = null,
        usage = null;

  const StreamChunk.finish(String this.finishReason)
      : delta = '',
        reasoning = false,
        call = null,
        reasoningIndex = 0,
        signature = null,
        encrypted = null,
        itemId = null,
        redacted = null,
        usage = null;

  const StreamChunk.usage(TokenUsage this.usage)
      : delta = '',
        reasoning = false,
        call = null,
        finishReason = null,
        reasoningIndex = 0,
        signature = null,
        encrypted = null,
        itemId = null,
        redacted = null;

  final String delta;
  final bool reasoning;
  final ToolCallPart? call;
  final String? finishReason;
  final int reasoningIndex;
  final String? signature;
  final String? encrypted;
  final String? itemId;
  final String? redacted;
  final TokenUsage? usage;

  bool get isFinish => finishReason != null;
  bool get isUsage => usage != null;
  bool get isText =>
      !reasoning && call == null && finishReason == null && usage == null;
  bool get isReasoning => reasoning;
}

class ChatTurn {
  const ChatTurn(this.role, this.content, {this.sourceId});

  final String role;
  final List<ContentPart> content;
  final String? sourceId;
}

class ToolSpec {
  const ToolSpec({
    required this.name,
    required this.description,
    required this.parameters,
  });

  final String name;
  final String description;
  final Map<String, dynamic> parameters;
}

/// Ensures tool parameters are always a flat root JSON object schema.
Map<String, dynamic> normalizeToolParameters(
  Map<String, dynamic> props,
  List<String> required,
) {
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
    final nested = Map<String, dynamic>.from(properties);
    schema['properties'] =
        Map<String, dynamic>.from(nested['properties'] as Map);
    final nestedRequired = nested['required'];
    if (nestedRequired is List && nestedRequired.isNotEmpty) {
      schema['required'] = [for (final f in nestedRequired) '$f'];
    }
  }
  return schema;
}

const attachmentBudget = 28 * 1024 * 1024;

/// Apply the actual route again on every retry. Admit PDFs in chronological
/// order so appending a message cannot displace a previously admitted file.
List<ChatTurn> attachmentsForTarget(List<ChatTurn> turns, ModelCaps caps) {
  var remaining = attachmentBudget; // allow room for JSON in a 32 MiB request
  final result = <ChatTurn>[];
  for (final turn in turns) {
    List<ContentPart>? changed;
    for (final (i, part) in turn.content.indexed) {
      String? fallback;
      if (part is ImagePart) {
        if (!caps.vision || part.data.length > remaining) {
          fallback = part.fallback;
        } else {
          remaining -= part.data.length;
        }
      } else if (part is PdfPart) {
        if (!caps.pdf || part.data.length > remaining) {
          fallback = part.fallback;
        } else {
          remaining -= part.data.length;
        }
      }
      if (fallback != null) {
        changed ??= [...turn.content];
        changed[i] = TextPart(fallback);
      }
    }
    result.add(changed == null
        ? turn
        : ChatTurn(turn.role, changed, sourceId: turn.sourceId));
  }
  return result;
}

List<ChatTurn> cleanTurns(List<ChatTurn> messages) => messages
    .where((m) => m.content.any((part) => switch (part) {
          TextPart(:final text) => text.trim().isNotEmpty,
          ImagePart(:final data) => data.isNotEmpty,
          PdfPart(:final data) => data.isNotEmpty,
          ReasoningPart(
            :final text,
            :final signature,
            :final encrypted,
            :final redacted
          ) =>
            text.trim().isNotEmpty ||
                signature != null ||
                encrypted != null ||
                redacted != null,
          ToolCallPart() => true,
          ToolResultPart() => true,
        }))
    .toList();

// ------------------------------------------------------------------ think tags

final _openThink = RegExp(r'<\s*(think|thought)\s*>', caseSensitive: false);
final _closeThink =
    RegExp(r'<\s*/\s*(think|thought)\s*>', caseSensitive: false);
const _tagStems = ['<think', '</think', '<thought', '</thought'];

int _partialTagLength(String buffer) {
  final max = buffer.length < 12 ? buffer.length : 12;
  for (var len = max; len > 0; len--) {
    final tail = buffer.substring(buffer.length - len).toLowerCase();
    for (final stem in _tagStems) {
      if (stem.startsWith(tail)) return len;
    }
  }
  return 0;
}

class ThinkSplitter {
  bool _thinking = false;
  String _hold = '';

  ({String reasoning, String text}) push(String delta) {
    var buffer = _hold + delta;
    _hold = '';
    final reasoning = StringBuffer();
    final text = StringBuffer();
    for (;;) {
      if (_thinking) {
        final m = _closeThink.firstMatch(buffer);
        if (m == null) {
          final keep = _partialTagLength(buffer);
          final cut = buffer.length - keep;
          reasoning.write(buffer.substring(0, cut));
          _hold = buffer.substring(cut);
          break;
        }
        reasoning.write(buffer.substring(0, m.start));
        buffer = buffer.substring(m.start + m.group(0)!.length);
        _thinking = false;
        continue;
      }
      final m = _openThink.firstMatch(buffer);
      if (m == null) {
        final keep = _partialTagLength(buffer);
        final cut = buffer.length - keep;
        text.write(buffer.substring(0, cut));
        _hold = buffer.substring(cut);
        break;
      }
      text.write(buffer.substring(0, m.start));
      buffer = buffer.substring(m.start + m.group(0)!.length);
      _thinking = true;
    }
    return (reasoning: reasoning.toString(), text: text.toString());
  }

  ({String reasoning, String text}) flush() {
    final rest = _hold;
    _hold = '';
    return (reasoning: '', text: _thinking ? '' : rest);
  }
}

// ------------------------------------------------------------------ serializers

Map<String, dynamic> parseToolArgs(String raw) {
  if (raw.trim().isEmpty) return {};
  try {
    final v = jsonDecode(raw);
    if (v is Map) return Map<String, dynamic>.from(v);
  } catch (_) {}
  return {};
}

List<Map<String, dynamic>> openAiTools(List<ToolSpec> tools) => [
      for (final t in tools)
        {
          'type': 'function',
          'function': {
            'name': t.name,
            'description': t.description,
            'parameters': t.parameters,
          },
        },
    ];

List<Map<String, dynamic>> responsesTools(List<ToolSpec> tools) => [
      for (final t in tools)
        {
          'type': 'function',
          'name': t.name,
          'description': t.description,
          'parameters': t.parameters,
        },
    ];

List<Map<String, dynamic>> anthropicTools(
  List<ToolSpec> tools, {
  Map<String, dynamic>? cacheControl,
}) =>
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

List<Map<String, dynamic>> _openAiContentParts(List<ContentPart> parts) => [
      for (final part in parts)
        if (part is TextPart)
          {'type': 'text', 'text': part.text}
        else if (part is ImagePart)
          {
            'type': 'image_url',
            'image_url': {'url': 'data:${part.mime};base64,${part.data}'},
          }
        else if (part is PdfPart)
          {
            'type': 'file',
            'file': {
              'filename': part.name,
              'file_data': 'data:application/pdf;base64,${part.data}',
            },
          },
    ];

String _plainText(List<ContentPart> parts) =>
    parts.whereType<TextPart>().map((p) => p.text).join('\n');

String _reasoningText(
  List<ContentPart> parts,
  ApiProtocol? protocol,
  String? providerId,
  String? modelId,
) {
  final out = <String>[];
  for (final part in parts.whereType<ReasoningPart>()) {
    if (part.redacted != null) continue;
    if (protocol != null &&
        providerId != null &&
        modelId != null &&
        !part.belongsTo(protocol, providerId, modelId)) {
      continue;
    }
    if (part.text.isNotEmpty) out.add(part.text);
  }
  return out.join('\n\n');
}

List<Map<String, dynamic>> openAiMessages(
  String system,
  List<ChatTurn> turns, {
  String instructionRole = 'system',
  bool requiresReasoningContent = false,
  ApiProtocol? targetProtocol,
  String? targetProviderId,
  String? targetModelId,
}) {
  final out = <Map<String, dynamic>>[];
  if (system.trim().isNotEmpty) {
    out.add({'role': instructionRole, 'content': system});
  }
  for (final turn in turns) {
    final calls = turn.content.whereType<ToolCallPart>().toList();
    final results = turn.content.whereType<ToolResultPart>().toList();
    if (results.isNotEmpty) {
      for (final r in results) {
        out.add({
          'role': 'tool',
          'tool_call_id': r.callId,
          'content': r.result,
        });
      }
      continue;
    }
    if (turn.role == 'assistant' && calls.isNotEmpty) {
      final text = _plainText(turn.content);
      final reasoning = _reasoningText(
        turn.content,
        targetProtocol,
        targetProviderId,
        targetModelId,
      );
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
              'function': {'name': c.name, 'arguments': jsonEncode(c.args)},
            },
        ],
      });
      continue;
    }
    // Keep the stable message byte-identical when this turn becomes history.
    final stable = <ContentPart>[];
    final tail = <String>[];
    for (final part in turn.content) {
      if (part is TextPart && part.ephemeral) {
        if (part.text.isNotEmpty) tail.add(part.text);
      } else {
        stable.add(part);
      }
    }
    if (stable.any((p) => p is ImagePart || p is PdfPart)) {
      out.add({'role': turn.role, 'content': _openAiContentParts(stable)});
    } else {
      final text = _plainText(stable);
      if (text.isNotEmpty) out.add({'role': turn.role, 'content': text});
    }
    if (tail.isNotEmpty) {
      out.add({'role': turn.role, 'content': tail.join('\n')});
    }
  }
  return out;
}

List<Map<String, dynamic>> responsesInput(
  List<ChatTurn> turns, {
  bool supportsToolImages = false,
  ApiProtocol? targetProtocol,
  String? targetProviderId,
  String? targetModelId,
}) {
  final out = <Map<String, dynamic>>[];
  for (final turn in turns) {
    final calls = turn.content.whereType<ToolCallPart>().toList();
    final results = turn.content.whereType<ToolResultPart>().toList();
    if (results.isNotEmpty) {
      for (final r in results) {
        final Object output = (supportsToolImages && r.images.isNotEmpty)
            ? [
                if (r.result.isNotEmpty)
                  {'type': 'input_text', 'text': r.result},
                for (final img in r.images)
                  {
                    'type': 'input_image',
                    'image_url': 'data:${img.mime};base64,${img.data}',
                  },
              ]
            : r.result;
        out.add({
          'type': 'function_call_output',
          'call_id': r.callId,
          'output': output,
        });
      }
      continue;
    }
    if (turn.role == 'assistant') {
      for (final r in turn.content.whereType<ReasoningPart>()) {
        if (targetProtocol != null &&
            targetProviderId != null &&
            targetModelId != null &&
            !r.belongsTo(targetProtocol, targetProviderId, targetModelId)) {
          continue;
        }
        if (r.encrypted == null || r.encrypted!.isEmpty) continue;
        out.add({
          'type': 'reasoning',
          if (r.itemId != null && r.itemId!.isNotEmpty) 'id': r.itemId,
          'summary': r.text.isNotEmpty
              ? [
                  {'type': 'summary_text', 'text': r.text},
                ]
              : const [],
          'encrypted_content': r.encrypted,
        });
      }
      final text = _plainText(turn.content);
      if (text.isNotEmpty) {
        out.add({
          'type': 'message',
          'role': 'assistant',
          'content': [
            {'type': 'output_text', 'text': text},
          ],
        });
      }
      for (final c in calls) {
        out.add({
          'type': 'function_call',
          'call_id': c.id,
          'name': c.name,
          'arguments': jsonEncode(c.args),
        });
      }
      continue;
    }
    final items = <Map<String, dynamic>>[
      for (final part in turn.content)
        if (part is TextPart && part.text.isNotEmpty)
          {'type': 'input_text', 'text': part.text}
        else if (part is ImagePart)
          {
            'type': 'input_image',
            'image_url': 'data:${part.mime};base64,${part.data}',
          }
        else if (part is PdfPart)
          {
            'type': 'input_file',
            'filename': part.name,
            'file_data': 'data:application/pdf;base64,${part.data}',
          },
    ];
    if (items.isEmpty) continue;
    out.add({'type': 'message', 'role': 'user', 'content': items});
  }
  return out;
}

List<Map<String, dynamic>> anthropicMessages(
  List<ChatTurn> turns, {
  bool supportsToolImages = false,
  Map<String, dynamic>? cacheControl,
  ApiProtocol? targetProtocol,
  String? targetProviderId,
  String? targetModelId,
}) {
  final out = <Map<String, dynamic>>[];

  void append(String role, List<Map<String, dynamic>> blocks) {
    if (blocks.isEmpty) return;
    if (out.isNotEmpty && out.last['role'] == role) {
      (out.last['content'] as List).addAll(blocks);
    } else {
      out.add({'role': role, 'content': blocks});
    }
  }

  for (final turn in turns) {
    final calls = turn.content.whereType<ToolCallPart>().toList();
    final results = turn.content.whereType<ToolResultPart>().toList();
    if (results.isNotEmpty) {
      append('user', [
        for (final r in results)
          {
            'type': 'tool_result',
            'tool_use_id': r.callId,
            if (r.isError) 'is_error': true,
            'content': (supportsToolImages && r.images.isNotEmpty)
                ? [
                    if (r.result.isNotEmpty) {'type': 'text', 'text': r.result},
                    for (final img in r.images)
                      {
                        'type': 'image',
                        'source': {
                          'type': 'base64',
                          'media_type': img.mime,
                          'data': img.data,
                        },
                      },
                  ]
                : r.result,
          },
      ]);
      continue;
    }
    if (turn.role == 'assistant') {
      final blocks = <Map<String, dynamic>>[];
      for (final r in turn.content.whereType<ReasoningPart>()) {
        if (targetProtocol != null &&
            targetProviderId != null &&
            targetModelId != null &&
            !r.belongsTo(targetProtocol, targetProviderId, targetModelId)) {
          continue;
        }
        if (r.redacted != null && r.redacted!.isNotEmpty) {
          blocks.add({'type': 'redacted_thinking', 'data': r.redacted});
        } else if (r.signature != null && r.signature!.isNotEmpty) {
          blocks.add({
            'type': 'thinking',
            'thinking': r.text,
            'signature': r.signature,
          });
        }
      }
      final text = _plainText(turn.content);
      if (text.isNotEmpty) blocks.add({'type': 'text', 'text': text});
      for (final c in calls) {
        blocks.add({
          'type': 'tool_use',
          'id': c.id,
          'name': c.name,
          'input': c.args,
        });
      }
      append('assistant', blocks);
      continue;
    }

    final blocks = <Map<String, dynamic>>[];
    for (final part in turn.content) {
      if (part is TextPart && part.text.isNotEmpty) {
        blocks.add({
          'type': 'text',
          'text': part.text,
          if (part.ephemeral) '_ephemeral': true,
        });
      } else if (part is ImagePart) {
        blocks.add({
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': part.mime,
            'data': part.data,
          },
        });
      } else if (part is PdfPart) {
        blocks.add({
          'type': 'document',
          'source': {
            'type': 'base64',
            'media_type': 'application/pdf',
            'data': part.data
          },
        });
      }
    }
    append('user', blocks);
  }

  // Place cache breakpoints: one on the last stable non-tool-result user block,
  // plus a second on the trailing tool_result block when a tool loop is in progress.
  if (cacheControl != null) {
    Map<String, dynamic>? lastStableUser;
    Map<String, dynamic>? lastToolResult;
    for (final msg in out) {
      final isUser = msg['role'] == 'user';
      final blocks = (msg['content'] as List).cast<Map<String, dynamic>>();
      for (final b in blocks) {
        final isEphemeral = b.remove('_ephemeral') == true;
        if (!isUser || isEphemeral) continue;
        if (b['type'] == 'tool_result') {
          lastToolResult = b;
        } else {
          lastStableUser = b;
        }
      }
    }
    if (lastStableUser != null) lastStableUser['cache_control'] = cacheControl;
    if (lastToolResult != null && !identical(lastToolResult, lastStableUser)) {
      lastToolResult['cache_control'] = cacheControl;
    }
  } else {
    for (final msg in out) {
      for (final b in (msg['content'] as List).cast<Map<String, dynamic>>()) {
        b.remove('_ephemeral');
      }
    }
  }

  return out;
}

// ------------------------------------------------------------ tool accumulator

class _PendingCall {
  String id = '';
  String name = '';
  final args = StringBuffer();
  Map<String, dynamic>? parsed;
}

class ToolCallAccumulator {
  final Map<Object, _PendingCall> _calls = {};
  final List<Object> _order = [];
  final Map<Object, Object> _responseAliases = {};

  _PendingCall _slot(Object key) => _calls.putIfAbsent(key, () {
        _order.add(key);
        return _PendingCall();
      });

  void feedOpenAi(Map<String, dynamic> event) {
    final choices = event['choices'];
    if (choices is! List || choices.isEmpty) return;
    final delta = (choices.first as Map)['delta'];
    if (delta is! Map) return;
    final list = delta['tool_calls'];
    if (list is! List) return;
    for (final raw in list) {
      if (raw is! Map) continue;
      final id = raw['id'];
      final index = (raw['index'] as num?)?.toInt();
      if (index == null && (id is! String || id.isEmpty)) continue;
      final slot = _slot(index ?? id as String);
      if (id is String && id.isNotEmpty) slot.id = id;
      final fn = raw['function'];
      if (fn is Map) {
        final name = fn['name'];
        if (name is String && name.isNotEmpty) slot.name += name;
        final args = fn['arguments'];
        if (args is String && args.isNotEmpty) slot.args.write(args);
      }
    }
  }

  void feedResponses(Map<String, dynamic> event) {
    final type = event['type'];
    if (type == 'response.output_item.added' ||
        type == 'response.output_item.done') {
      final item = event['item'];
      if (item is! Map || item['type'] != 'function_call') return;
      final outputIndex = event['output_index'];
      final itemId = item['id'];
      final callId = item['call_id'];
      final key = outputIndex ?? itemId ?? callId;
      if (key == null) return;
      for (final alias in [itemId, callId, outputIndex]) {
        if (alias != null) _responseAliases[alias] = key;
      }
      final slot = _slot(key);
      if (callId is String && callId.isNotEmpty) slot.id = callId;
      final name = item['name'];
      if (name is String && name.isNotEmpty) slot.name = name;
      final args = item['arguments'];
      if (args is String && args.isNotEmpty && slot.args.isEmpty) {
        slot.args.write(args);
      }
    } else if (type == 'response.function_call_arguments.delta') {
      final key = _responseKey(event);
      if (key == null) return;
      final delta = event['delta'];
      if (delta is String && delta.isNotEmpty) _slot(key).args.write(delta);
    } else if (type == 'response.function_call_arguments.done') {
      final key = _responseKey(event);
      if (key == null) return;
      final args = event['arguments'];
      if (args is String && args.isNotEmpty) {
        final slot = _slot(key);
        slot.args
          ..clear()
          ..write(args);
      }
    }
  }

  Object? _responseKey(Map<String, dynamic> event) {
    final itemId = event['item_id'];
    final outputIndex = event['output_index'];
    return _responseAliases[itemId] ??
        _responseAliases[outputIndex] ??
        itemId ??
        outputIndex;
  }

  void feedAnthropic(Map<String, dynamic> event) {
    final type = event['type'];
    final index = (event['index'] as num?)?.toInt() ?? 0;
    if (type == 'content_block_start') {
      final block = event['content_block'];
      if (block is! Map || block['type'] != 'tool_use') return;
      final slot = _slot(index);
      if (block['id'] is String) slot.id = block['id'] as String;
      if (block['name'] is String) slot.name = block['name'] as String;
      if (block['input'] is Map && (block['input'] as Map).isNotEmpty) {
        slot.parsed = Map<String, dynamic>.from(block['input'] as Map);
      }
    } else if (type == 'content_block_delta') {
      final delta = event['delta'];
      if (delta is! Map || delta['type'] != 'input_json_delta') return;
      final partial = delta['partial_json'];
      if (partial is String && partial.isNotEmpty) {
        _slot(index).args.write(partial);
      }
    }
  }

  List<ToolCallPart> drain() {
    final out = <ToolCallPart>[];
    var seq = 0;
    for (final key in _order) {
      final slot = _calls[key]!;
      if (slot.name.isEmpty) continue;
      final rawArgs = slot.args.toString();
      out.add(ToolCallPart(
        id: slot.id.isNotEmpty ? slot.id : 'call_${seq++}',
        name: slot.name,
        args: rawArgs.trim().isNotEmpty
            ? parseToolArgs(rawArgs)
            : (slot.parsed ?? {}),
      ));
    }
    return out;
  }
}

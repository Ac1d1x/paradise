import 'dart:convert';
import 'dart:math' as math;

import 'content.dart';
import 'errors.dart';
import 'model_id.dart';
import 'schema.dart';
import 'transport.dart';
import 'wire.dart';

class ModelRequest {
  const ModelRequest({
    required this.provider,
    required this.key,
    required this.modelId,
    this.modelEntry,
    required this.system,
    required this.messages,
    this.tools = const [],
    required this.temperature,
    required this.maxOutput,
    this.params = ModelParams.none,
    this.timeout = const TimeoutPolicy(),
    this.cancel,
    this.settings,
    this.sessionId,
    this.supportsVision = false,
  });

  final Provider provider;
  final ApiKeyEntry key;
  final String modelId;
  final ModelEntry? modelEntry;
  final String system;
  final List<ChatTurn> messages;
  final List<ToolSpec> tools;
  final double temperature;
  final int maxOutput;
  final ModelParams params;
  final TimeoutPolicy timeout;
  final AiCancel? cancel;
  final AiGatewaySettings? settings;
  final String? sessionId;
  final bool supportsVision;

  ApiProtocol get protocol => resolveProtocol(provider, modelEntry);
  double get effectiveTemperature => params.temperature ?? temperature;
  int get effectiveMaxOutput => params.maxOutput ?? maxOutput;
  bool get allowTools => (modelEntry?.tools ?? true) && tools.isNotEmpty;
  bool get streaming => modelEntry?.streaming ?? true;
}

abstract interface class ProtocolClient {
  Stream<StreamChunk> stream(ModelRequest req);
}

/// Test seam to swap in a deterministic fake protocol client.
ProtocolClient Function(ApiProtocol protocol)? protocolOverride;

ProtocolClient protocolClientFor(ApiProtocol protocol) {
  final override = protocolOverride;
  if (override != null) return override(protocol);
  return switch (protocol) {
    ApiProtocol.openaiChat => const _OpenAiChatProtocol(),
    ApiProtocol.openaiResponses => const _OpenAiResponsesProtocol(),
    ApiProtocol.anthropic => const _AnthropicProtocol(),
  };
}

// ------------------------------------------------------------ compat helpers

final _reasoningIdRe = RegExp(r'^(?:gpt-[56](?:[.-]|$)|o[134](?:-|$))');
final _claudeAdaptiveRe = RegExp(
  r'^claude-(?:(?:opus|sonnet|haiku|fable|mythos)-)?(?:[5-9](?:-|$)|4-(?:[7-9]|\d{2})(?:-|$))',
);

String _bareModelId(String raw) {
  final tail = raw.contains('/') ? raw.split('/').last : raw;
  return normalizeModelId(tail);
}

bool _isReasoningModel(ModelRequest req) {
  if (req.modelEntry?.reasoning == true) return true;
  final id = _bareModelId(req.modelId);
  return _reasoningIdRe.hasMatch(id) ||
      RegExp(r'^(?:deepseek-r[12]|qwq)(?:-|$)').hasMatch(id) ||
      id.contains('reasoner') ||
      id.contains('thinking');
}

/// Models whose upstream API rejects disabling reasoning (`effort: "none"` or
/// `thinking: disabled`). For these models [ReasoningEffort.off] safely
/// degrades to the lowest supported effort (`"low"`) instead of failing with 400.
bool _requiresReasoning(String modelId) {
  final id = _bareModelId(modelId);
  if (RegExp(r'^o[134](?:-|$)').hasMatch(id)) return true;
  if (id == 'gpt-5' ||
      RegExp(r'^gpt-5-(?:mini|nano|pro|codex|\d{4})(?:-|$)').hasMatch(id)) {
    return true;
  }
  if (RegExp(r'^gpt-[56](?:-\d+)*-pro(?:-|$)').hasMatch(id)) return true;
  if (RegExp(r'^deepseek-(?:r[12]|reasoner)(?:-|$)').hasMatch(id)) return true;
  if (RegExp(r'^qwq(?:-|$)').hasMatch(id)) return true;
  if (RegExp(r'^gemini-2-5-pro(?:-|$)').hasMatch(id)) return true;
  if (id.contains('reasoner') || id.contains('thinking')) return true;
  return false;
}

String _safeEffortWire(ReasoningEffort effort, String modelId) {
  if (effort == ReasoningEffort.off) {
    return _requiresReasoning(modelId) ? 'low' : 'none';
  }
  return effort.name;
}

String? _clampCacheKey(String? raw) {
  final v = raw?.trim() ?? '';
  if (v.isEmpty) return null;
  return String.fromCharCodes(v.runes.take(64));
}

String _normalizeFinish(String? raw) {
  final reason = (raw ?? '').trim().toLowerCase();
  if (reason == 'max_tokens' || reason == 'max_output_tokens') return 'length';
  return reason;
}

bool _hasTemperature(ModelRequest req) =>
    req.params.temperature != null || req.effectiveTemperature > 0;

Iterable<StreamChunk> _splitChunks(({String reasoning, String text}) s) sync* {
  if (s.reasoning.isNotEmpty) yield StreamChunk.reasoning(s.reasoning);
  if (s.text.isNotEmpty) yield StreamChunk.text(s.text);
}

// ---------------------------------------------------------- OpenAI Chat

Map<String, dynamic> buildOpenAiChatBody(
  ModelRequest req,
  List<ChatTurn> turns, {
  required bool stream,
}) {
  final compat = req.provider.compat;
  final reasoningModel = _isReasoningModel(req);
  final useDeveloper = switch (compat.instructionRole) {
    InstructionRole.developer => true,
    InstructionRole.system => false,
    InstructionRole.auto => false,
  };
  final maxField = switch (compat.maxTokensField) {
    MaxTokensField.maxCompletionTokens => 'max_completion_tokens',
    MaxTokensField.maxTokens => 'max_tokens',
    MaxTokensField.auto =>
      useDeveloper && reasoningModel ? 'max_completion_tokens' : 'max_tokens',
  };
  final isDeepSeekStyle =
      compat.reasoningStyle == ReasoningStyle.deepseekThinking;

  final body = <String, dynamic>{
    'model': req.modelId,
    'stream': stream,
    'messages': openAiMessages(
      req.system,
      turns,
      instructionRole: useDeveloper ? 'developer' : 'system',
      requiresReasoningContent: isDeepSeekStyle && reasoningModel,
      targetProtocol: ApiProtocol.openaiChat,
      targetProviderId: req.provider.id,
      targetModelId: req.modelId,
    ),
  };

  if (stream && compat.streamUsage) {
    body['stream_options'] = {'include_usage': true};
  }
  if (req.allowTools) body['tools'] = openAiTools(req.tools);
  if (compat.promptCache) {
    final key = _clampCacheKey(req.sessionId);
    if (key != null && compat.instructionRole == InstructionRole.developer) {
      body['prompt_cache_key'] = key;
    }
  }

  final effort = req.params.reasoning;
  final effectiveStyle = compat.reasoningStyle == ReasoningStyle.auto
      ? (reasoningModel ? ReasoningStyle.openaiEffort : ReasoningStyle.none)
      : compat.reasoningStyle;

  String? appliedEffort;
  if (reasoningModel) {
    if (effectiveStyle == ReasoningStyle.deepseekThinking) {
      if (effort != ReasoningEffort.off || !_requiresReasoning(req.modelId)) {
        body['thinking'] = {
          'type': effort == ReasoningEffort.off ? 'disabled' : 'enabled',
        };
      }
    } else if (effectiveStyle == ReasoningStyle.openrouterReasoning &&
        effort != ReasoningEffort.auto) {
      appliedEffort = _safeEffortWire(effort, req.modelId);
      body['reasoning'] = {'effort': appliedEffort};
    } else if (effectiveStyle == ReasoningStyle.openaiEffort &&
        effort != ReasoningEffort.auto) {
      appliedEffort = _safeEffortWire(effort, req.modelId);
      body['reasoning_effort'] = appliedEffort;
    }
  }

  final thinkingDisabled = appliedEffort == 'none' ||
      (effectiveStyle == ReasoningStyle.deepseekThinking &&
          effort == ReasoningEffort.off &&
          !_requiresReasoning(req.modelId));
  final suppressSampling = reasoningModel &&
      !thinkingDisabled &&
      (effectiveStyle == ReasoningStyle.deepseekThinking ||
          compat.instructionRole == InstructionRole.developer);
  if (!suppressSampling && _hasTemperature(req)) {
    body['temperature'] = req.effectiveTemperature;
  }
  if (!suppressSampling && req.params.topP != null) {
    body['top_p'] = req.params.topP;
  }
  if (req.effectiveMaxOutput > 0) {
    body[maxField] = req.effectiveMaxOutput;
  }
  return deepMergeJson(body, req.provider.extraBody);
}

class _OpenAiChatParser {
  final _splitter = ThinkSplitter();

  Iterable<StreamChunk> parseEvent(Map<String, dynamic> event) sync* {
    final usage = event['usage'];
    if (usage is Map) {
      final details = usage['prompt_tokens_details'];
      final cached = details is Map
          ? (details['cached_tokens'] as num?)?.toInt() ?? 0
          : 0;
      final dsCached = (usage['prompt_cache_hit_tokens'] as num?)?.toInt() ?? 0;
      final merged = TokenUsage(
        inputTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
        outputTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
        cacheReadTokens: cached > 0 ? cached : dsCached,
      );
      if (!merged.isEmpty) yield StreamChunk.usage(merged);
    }
    final choices = event['choices'];
    if (choices is! List || choices.isEmpty) return;
    final choice = choices.first as Map;
    final finish = _normalizeFinish(choice['finish_reason'] as String?);
    if (finish.isNotEmpty) yield StreamChunk.finish(finish);
    final delta = choice['delta'];
    if (delta is! Map) return;
    final reasoning = delta['reasoning_content'] ??
        delta['reasoning'] ??
        delta['reasoning_text'];
    if (reasoning is String && reasoning.isNotEmpty) {
      yield StreamChunk.reasoning(reasoning);
    }
    final content = delta['content'];
    if (content is String && content.isNotEmpty) {
      yield* _splitChunks(_splitter.push(content));
    }
  }

  Iterable<StreamChunk> flush() => _splitChunks(_splitter.flush());

  Iterable<StreamChunk> parseNonStream(Map<String, dynamic> data) sync* {
    final usage = data['usage'];
    if (usage is Map) {
      final merged = TokenUsage(
        inputTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
        outputTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
      );
      if (!merged.isEmpty) yield StreamChunk.usage(merged);
    }
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) return;
    final choice = choices.first as Map;
    final msg = choice['message'];
    if (msg is Map) {
      final reasoning = msg['reasoning_content'] ?? msg['reasoning'];
      if (reasoning is String && reasoning.isNotEmpty) {
        yield StreamChunk.reasoning(reasoning);
      }
      final content = msg['content'];
      if (content is String && content.isNotEmpty) {
        yield* _splitChunks(_splitter.push(content));
        yield* _splitChunks(_splitter.flush());
      }
      final calls = msg['tool_calls'];
      if (calls is List) {
        var seq = 0;
        for (final raw in calls) {
          if (raw is! Map) continue;
          final fn = raw['function'];
          if (fn is! Map || fn['name'] is! String) continue;
          yield StreamChunk.tool(ToolCallPart(
            id: raw['id'] as String? ?? 'call_${seq++}',
            name: fn['name'] as String,
            args: parseToolArgs(fn['arguments'] as String? ?? ''),
          ));
        }
      }
    }
    final finish = _normalizeFinish(choice['finish_reason'] as String?);
    if (finish.isNotEmpty) yield StreamChunk.finish(finish);
  }
}

// ------------------------------------------------------ OpenAI Responses

Map<String, dynamic> buildOpenAiResponsesBody(
  ModelRequest req,
  List<ChatTurn> turns, {
  required bool stream,
}) {
  final compat = req.provider.compat;
  final reasoningModel = _isReasoningModel(req);
  final effort = switch (req.params.reasoning) {
    ReasoningEffort.auto => reasoningModel ? 'medium' : null,
    ReasoningEffort.off =>
      reasoningModel ? (_requiresReasoning(req.modelId) ? 'low' : 'none') : null,
    final explicit => reasoningModel ? explicit.name : null,
  };

  final body = <String, dynamic>{
    'model': req.modelId,
    'stream': stream,
    'store': false,
    'instructions': req.system,
    'input': responsesInput(
      turns,
      supportsToolImages: req.supportsVision,
      targetProtocol: ApiProtocol.openaiResponses,
      targetProviderId: req.provider.id,
      targetModelId: req.modelId,
    ),
  };

  if (compat.promptCache) {
    final key = _clampCacheKey(req.sessionId);
    if (key != null) body['prompt_cache_key'] = key;
  }
  if (req.allowTools) body['tools'] = responsesTools(req.tools);
  if (effort != null && compat.reasoningStyle != ReasoningStyle.none) {
    body['reasoning'] = {'effort': effort, 'summary': 'auto'};
    if (effort != 'none') body['include'] = ['reasoning.encrypted_content'];
  }

  final suppressSampling = reasoningModel && effort != 'none';
  if (!suppressSampling && _hasTemperature(req)) {
    body['temperature'] = req.effectiveTemperature;
  }
  if (!suppressSampling && req.params.topP != null) {
    body['top_p'] = req.params.topP;
  }
  if (req.effectiveMaxOutput > 0) {
    body['max_output_tokens'] = math.max(16, req.effectiveMaxOutput);
  }
  return deepMergeJson(body, req.provider.extraBody);
}

class _ResponsesReasoningState {
  final text = StringBuffer();
  bool streamed = false;
}

class _OpenAiResponsesParser {
  final Map<int, _ResponsesReasoningState> _open = {};

  Iterable<StreamChunk> parseEvent(Map<String, dynamic> event) sync* {
    final type = event['type'] is String ? event['type'] as String : '';
    if (type == 'response.completed' || type == 'response.incomplete') {
      final response = event['response'];
      final usage = response is Map ? response['usage'] : null;
      if (usage is Map) {
        final details = usage['input_tokens_details'];
        final cached = details is Map
            ? (details['cached_tokens'] as num?)?.toInt() ?? 0
            : 0;
        final merged = TokenUsage(
          inputTokens: (usage['input_tokens'] as num?)?.toInt() ?? 0,
          outputTokens: (usage['output_tokens'] as num?)?.toInt() ?? 0,
          cacheReadTokens: cached,
        );
        if (!merged.isEmpty) yield StreamChunk.usage(merged);
      }
    }
    if (type == 'response.incomplete') {
      final response = event['response'];
      final details = response is Map ? response['incomplete_details'] : null;
      final reason = details is Map
          ? _normalizeFinish(details['reason'] as String?)
          : '';
      yield StreamChunk.finish(reason.isEmpty ? 'incomplete' : reason);
      return;
    }
    final index = (event['output_index'] as num?)?.toInt() ?? 0;
    final delta = event['delta'];
    if (type == 'response.reasoning_summary_text.delta' ||
        type == 'response.reasoning_text.delta') {
      if (delta is! String || delta.isEmpty) return;
      final state = _open.putIfAbsent(index, _ResponsesReasoningState.new);
      state.text.write(delta);
      state.streamed = true;
      yield StreamChunk.reasoning(delta, reasoningIndex: index);
      return;
    }
    if (type == 'response.reasoning_summary_part.done') {
      _open.putIfAbsent(index, _ResponsesReasoningState.new).text.write('\n\n');
      yield StreamChunk.reasoning('\n\n', reasoningIndex: index);
      return;
    }
    if (type == 'response.output_text.delta' ||
        type == 'response.refusal.delta') {
      if (delta is String && delta.isNotEmpty) yield StreamChunk.text(delta);
      return;
    }
    if (type != 'response.output_item.done') return;
    final item = event['item'];
    if (item is! Map || item['type'] != 'reasoning') return;
    final state = _open.remove(index) ?? _ResponsesReasoningState();
    String joined(Object? parts) {
      if (parts is! List) return '';
      return [
        for (final p in parts)
          if (p is Map && p['text'] is String) p['text'] as String,
      ].join('\n\n');
    }

    final full = joined(item['summary']).isNotEmpty
        ? joined(item['summary'])
        : joined(item['content']);
    final initial = !state.streamed && full.isNotEmpty ? full : '';
    yield StreamChunk.reasoning(
      initial,
      reasoningIndex: index,
      encrypted: item['encrypted_content'] as String?,
      itemId: item['id'] as String?,
    );
  }

  Iterable<StreamChunk> parseNonStream(Map<String, dynamic> data) sync* {
    final usage = data['usage'];
    if (usage is Map) {
      final merged = TokenUsage(
        inputTokens: (usage['input_tokens'] as num?)?.toInt() ?? 0,
        outputTokens: (usage['output_tokens'] as num?)?.toInt() ?? 0,
      );
      if (!merged.isEmpty) yield StreamChunk.usage(merged);
    }
    final output = data['output'];
    if (output is! List) return;
    var seq = 0;
    for (final raw in output) {
      if (raw is! Map) continue;
      final type = raw['type'];
      if (type == 'message') {
        final content = raw['content'];
        if (content is List) {
          for (final c in content) {
            if (c is Map && c['text'] is String) {
              yield StreamChunk.text(c['text'] as String);
            }
          }
        }
      } else if (type == 'function_call' && raw['name'] is String) {
        yield StreamChunk.tool(ToolCallPart(
          id: raw['call_id'] as String? ?? raw['id'] as String? ?? 'call_${seq++}',
          name: raw['name'] as String,
          args: parseToolArgs(raw['arguments'] as String? ?? ''),
        ));
      }
    }
  }
}

// ------------------------------------------------------------ Anthropic

int _anthropicBudget(ModelRequest req, int maxTokens) {
  final effort = req.params.reasoning;
  if (effort == ReasoningEffort.auto) {
    return (req.modelEntry?.reasoning ?? false)
        ? (maxTokens ~/ 2).clamp(1024, 8192).toInt()
        : 0;
  }
  final desired = switch (effort) {
    ReasoningEffort.low => 1024,
    ReasoningEffort.medium => 4096,
    ReasoningEffort.high => 8192,
    _ => 0,
  };
  final budget = math.min(desired, maxTokens - 1025);
  return budget >= 1024 ? budget : 0;
}

Map<String, dynamic> buildAnthropicBody(
  ModelRequest req,
  List<ChatTurn> turns, {
  required bool stream,
}) {
  final compat = req.provider.compat;
  final cacheControl = compat.promptCache ? const {'type': 'ephemeral'} : null;
  final catalogMax = req.modelEntry?.maxOutput ?? 0;
  final maxTokens = req.effectiveMaxOutput > 0
      ? req.effectiveMaxOutput
      : (catalogMax == 0 ? 4096 : math.max(1024, catalogMax));

  final adaptive = compat.reasoningStyle == ReasoningStyle.anthropicAdaptive ||
      (compat.reasoningStyle == ReasoningStyle.auto &&
          _claudeAdaptiveRe.hasMatch(normalizeModelId(req.modelId)));
  final disableThinking = compat.reasoningStyle == ReasoningStyle.none;
  final budget = (adaptive || disableThinking)
      ? 0
      : _anthropicBudget(req, maxTokens);

  final body = <String, dynamic>{
    'model': req.modelId,
    'max_tokens': budget > 0 ? math.max(maxTokens, budget + 1024) : maxTokens,
    'messages': anthropicMessages(
      turns,
      supportsToolImages: req.supportsVision,
      cacheControl: cacheControl,
      targetProtocol: ApiProtocol.anthropic,
      targetProviderId: req.provider.id,
      targetModelId: req.modelId,
    ),
    'stream': stream,
  };

  if (req.system.trim().isNotEmpty) {
    body['system'] = [
      {
        'type': 'text',
        'text': req.system,
        if (cacheControl != null) 'cache_control': cacheControl,
      },
    ];
  }

  if (!adaptive && budget == 0) {
    if (req.params.topP != null) {
      body['top_p'] = req.params.topP;
    } else if (_hasTemperature(req)) {
      body['temperature'] = req.effectiveTemperature;
    }
  }

  if (!disableThinking) {
    if (adaptive && req.params.reasoning != ReasoningEffort.off) {
      body['thinking'] = {'type': 'adaptive'};
      final effort = switch (req.params.reasoning) {
        ReasoningEffort.low => 'low',
        ReasoningEffort.medium => 'medium',
        _ => 'high',
      };
      body['output_config'] = {'effort': effort};
    } else if (budget > 0) {
      body['thinking'] = {'type': 'enabled', 'budget_tokens': budget};
    }
  }

  if (req.allowTools) {
    body['tools'] = anthropicTools(req.tools, cacheControl: cacheControl);
  }
  return deepMergeJson(body, req.provider.extraBody);
}

class _AnthropicReasoningState {
  _AnthropicReasoningState({this.redacted});
  final String? redacted;
  final text = StringBuffer();
  final signature = StringBuffer();
}

class _AnthropicParser {
  final Map<int, _AnthropicReasoningState> _open = {};

  Iterable<StreamChunk> parseEvent(Map<String, dynamic> event) sync* {
    final type = event['type'];
    final index = (event['index'] as num?)?.toInt() ?? 0;
    if (type == 'message_start') {
      final msg = event['message'];
      final usage = msg is Map ? msg['usage'] : null;
      if (usage is Map) {
        final u = TokenUsage(
          inputTokens: (usage['input_tokens'] as num?)?.toInt() ?? 0,
          outputTokens: (usage['output_tokens'] as num?)?.toInt() ?? 0,
          cacheReadTokens:
              (usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0,
          cacheWriteTokens:
              (usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0,
        );
        if (!u.isEmpty) yield StreamChunk.usage(u);
      }
      return;
    }
    if (type == 'message_delta') {
      final usage = event['usage'];
      if (usage is Map) {
        final u = TokenUsage(
          inputTokens: (usage['input_tokens'] as num?)?.toInt() ?? 0,
          outputTokens: (usage['output_tokens'] as num?)?.toInt() ?? 0,
          cacheReadTokens:
              (usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0,
          cacheWriteTokens:
              (usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0,
        );
        if (!u.isEmpty) yield StreamChunk.usage(u);
      }
      final delta = event['delta'];
      final reason = delta is Map
          ? _normalizeFinish(delta['stop_reason'] as String?)
          : '';
      if (reason.isNotEmpty) yield StreamChunk.finish(reason);
      return;
    }
    if (type == 'content_block_start') {
      final block = event['content_block'];
      if (block is! Map) return;
      if (block['type'] == 'thinking') {
        final state = _open.putIfAbsent(index, _AnthropicReasoningState.new);
        final initial = block['thinking'];
        if (initial is String && initial.isNotEmpty) {
          state.text.write(initial);
          yield StreamChunk.reasoning(initial, reasoningIndex: index);
        }
        final sig = block['signature'];
        if (sig is String && sig.isNotEmpty) state.signature.write(sig);
      } else if (block['type'] == 'redacted_thinking') {
        final data = block['data'];
        if (data is String && data.isNotEmpty) {
          _open[index] = _AnthropicReasoningState(redacted: data);
          yield StreamChunk.reasoning(
            '[Reasoning redacted]',
            reasoningIndex: index,
            redacted: data,
          );
        }
      } else if (block['type'] == 'text') {
        final text = block['text'];
        if (text is String && text.isNotEmpty) yield StreamChunk.text(text);
      }
      return;
    }
    if (type == 'content_block_delta') {
      final delta = event['delta'];
      if (delta is! Map) return;
      if (delta['type'] == 'text_delta') {
        final text = delta['text'];
        if (text is String && text.isNotEmpty) yield StreamChunk.text(text);
        return;
      }
      final state = _open[index];
      if (state == null || state.redacted != null) return;
      if (delta['type'] == 'thinking_delta') {
        final thinking = delta['thinking'];
        if (thinking is String && thinking.isNotEmpty) {
          state.text.write(thinking);
          yield StreamChunk.reasoning(thinking, reasoningIndex: index);
        }
      } else if (delta['type'] == 'signature_delta') {
        final sig = delta['signature'];
        if (sig is String && sig.isNotEmpty) state.signature.write(sig);
      }
      return;
    }
    if (type == 'content_block_stop') {
      final state = _open.remove(index);
      if (state == null || state.redacted != null || state.signature.isEmpty) {
        return;
      }
      yield StreamChunk.reasoning(
        '',
        reasoningIndex: index,
        signature: state.signature.toString(),
      );
    }
  }

  Iterable<StreamChunk> parseNonStream(Map<String, dynamic> data) sync* {
    final usage = data['usage'];
    if (usage is Map) {
      final u = TokenUsage(
        inputTokens: (usage['input_tokens'] as num?)?.toInt() ?? 0,
        outputTokens: (usage['output_tokens'] as num?)?.toInt() ?? 0,
        cacheReadTokens:
            (usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0,
        cacheWriteTokens:
            (usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0,
      );
      if (!u.isEmpty) yield StreamChunk.usage(u);
    }
    final content = data['content'];
    if (content is List) {
      var seq = 0;
      for (final block in content) {
        if (block is! Map) continue;
        final type = block['type'];
        if (type == 'text' && block['text'] is String) {
          yield StreamChunk.text(block['text'] as String);
        } else if (type == 'thinking' && block['thinking'] is String) {
          yield StreamChunk.reasoning(
            block['thinking'] as String,
            signature: block['signature'] as String?,
          );
        } else if (type == 'tool_use' && block['name'] is String) {
          yield StreamChunk.tool(ToolCallPart(
            id: block['id'] as String? ?? 'call_${seq++}',
            name: block['name'] as String,
            args: block['input'] is Map
                ? Map<String, dynamic>.from(block['input'] as Map)
                : {},
          ));
        }
      }
    }
    final reason = _normalizeFinish(data['stop_reason'] as String?);
    if (reason.isNotEmpty) yield StreamChunk.finish(reason);
  }
}

// ------------------------------------------------------------ shared runner

Stream<StreamChunk> _executeHttp(
  ModelRequest req, {
  required Map<String, dynamic> body,
  required void Function(ToolCallAccumulator tools, Map<String, dynamic> event)
      feedTools,
  required Iterable<StreamChunk> Function(Map<String, dynamic> event) parseSse,
  required Iterable<StreamChunk> Function(Map<String, dynamic> data)
      parseNonStream,
  Iterable<StreamChunk> Function()? flush,
}) async* {
  final apiKey = req.key.secret;
  final secrets = [apiKey];
  final url = joinUrl(
    req.provider.baseUrl,
    chatPathFor(req.provider, protocol: req.protocol),
  );
  final timeout = req.timeout;
  final connectMs = timeout.totalMs > 0
      ? math.min(timeout.connectMs, timeout.totalMs)
      : timeout.connectMs;
  final clock = Stopwatch()..start();

  final live = await postJsonStream(
    withQueryKey(req.provider, url, apiKey),
    headers: buildHeaders(
      req.provider,
      apiKey,
      protocol: req.protocol,
      settings: req.settings,
      sessionId: req.sessionId,
    ),
    body: body,
    timeout: Duration(milliseconds: connectMs),
    cancel: req.cancel,
    secrets: secrets,
  );

  final remaining = timeout.totalMs > 0
      ? Duration(milliseconds: timeout.totalMs) - clock.elapsed
      : Duration.zero;

  if (!req.streaming) {
    try {
      final readLimit = remaining > Duration.zero
          ? remaining
          : Duration(milliseconds: timeout.idleMs);
      final bytes = await live.response.stream.toBytes().timeout(readLimit);
      final raw = utf8.decode(bytes, allowMalformed: true);
      final parsed = safeParseJson(raw);
      if (parsed == null) {
        throw const AiError(AiErrorKind.server, 'Invalid JSON response');
      }
      final err = classifyStreamError(parsed, secrets: secrets);
      if (err != null) throw err;
      for (final chunk in parseNonStream(parsed)) {
        yield chunk;
      }
      return;
    } catch (cause) {
      throw toAiError(cause).redacted(secrets);
    } finally {
      live.close();
    }
  }

  final tools = ToolCallAccumulator();
  try {
    if (timeout.totalMs > 0 && remaining <= Duration.zero) {
      if (req.cancel?.cancelled == true) {
        throw const AiError(AiErrorKind.aborted, 'Stopped');
      }
      throw const AiError(AiErrorKind.timeout, 'Request timed out');
    }
    await for (final event in readSse(
      live,
      firstEvent: Duration(milliseconds: timeout.firstEventMs),
      idle: Duration(milliseconds: timeout.idleMs),
      total: remaining,
      cancel: req.cancel,
    )) {
      final parsed = safeParseJson(event.data);
      if (parsed != null) {
        final err = classifyStreamError(parsed, secrets: secrets);
        if (err != null) throw err;
        if (parsed['type'] == 'response.failed') {
          final resp = parsed['response'];
          if (resp is Map<String, dynamic>) {
            final fail = classifyStreamError(resp, secrets: secrets);
            if (fail != null) throw fail;
          }
          throw const AiError(
            AiErrorKind.server,
            'The provider returned an error event',
          );
        }
        if (parsed['type'] == 'error' || event.event == 'error') {
          throw const AiError(
            AiErrorKind.server,
            'The provider returned an error event',
          );
        }
        feedTools(tools, parsed);
        for (final chunk in parseSse(parsed)) {
          yield chunk;
        }
      } else if (event.event == 'error') {
        throw const AiError(
          AiErrorKind.server,
          'The provider returned an error event',
        );
      }
    }
  } catch (cause) {
    throw toAiError(cause).redacted(secrets);
  } finally {
    live.close();
  }

  if (flush != null) {
    for (final chunk in flush()) {
      yield chunk;
    }
  }
  for (final call in tools.drain()) {
    yield StreamChunk.tool(call);
  }
}

class _OpenAiChatProtocol implements ProtocolClient {
  const _OpenAiChatProtocol();

  @override
  Stream<StreamChunk> stream(ModelRequest req) {
    final turns = cleanTurns(req.messages);
    final parser = _OpenAiChatParser();
    return _executeHttp(
      req,
      body: buildOpenAiChatBody(req, turns, stream: req.streaming),
      feedTools: (t, e) => t.feedOpenAi(e),
      parseSse: parser.parseEvent,
      parseNonStream: parser.parseNonStream,
      flush: parser.flush,
    );
  }
}

class _OpenAiResponsesProtocol implements ProtocolClient {
  const _OpenAiResponsesProtocol();

  @override
  Stream<StreamChunk> stream(ModelRequest req) {
    final turns = cleanTurns(req.messages);
    final parser = _OpenAiResponsesParser();
    return _executeHttp(
      req,
      body: buildOpenAiResponsesBody(req, turns, stream: req.streaming),
      feedTools: (t, e) => t.feedResponses(e),
      parseSse: parser.parseEvent,
      parseNonStream: parser.parseNonStream,
    );
  }
}

class _AnthropicProtocol implements ProtocolClient {
  const _AnthropicProtocol();

  @override
  Stream<StreamChunk> stream(ModelRequest req) {
    final turns = cleanTurns(req.messages);
    final parser = _AnthropicParser();
    return _executeHttp(
      req,
      body: buildAnthropicBody(req, turns, stream: req.streaming),
      feedTools: (t, e) => t.feedAnthropic(e),
      parseSse: parser.parseEvent,
      parseNonStream: parser.parseNonStream,
    );
  }
}

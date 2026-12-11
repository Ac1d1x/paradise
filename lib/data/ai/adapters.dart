import 'dart:math' as math;

import 'adapter.dart';
import 'errors.dart';
import 'fetcher.dart';
import 'model_id.dart';
import 'provider_model.dart';
import 'sse.dart';
import 'tool_wire.dart';

class _OpenAiChatCompat {
  const _OpenAiChatCompat({
    required this.official,
    required this.deepSeek,
    required this.openRouter,
    required this.reasoningModel,
    required this.developerRole,
    required this.reasoningEffort,
    required this.requiresReasoningContent,
    required this.maxTokensField,
    required this.streamOptions,
  });

  final bool official;
  final bool deepSeek;
  final bool openRouter;
  final bool reasoningModel;
  final bool developerRole;
  final bool reasoningEffort;
  final bool requiresReasoningContent;
  final String maxTokensField;
  final bool streamOptions;
}

final _openAiReasoningModel = RegExp(r'^(?:gpt-[56](?:[.-]|$)|o[134](?:-|$))');

String _hostOf(Provider provider) =>
    (Uri.tryParse(provider.baseUrl.trim())?.host ?? '').toLowerCase();

bool _isDeepSeekHost(String host) =>
    host == 'deepseek.com' || host.endsWith('.deepseek.com');
bool _isOpenRouterHost(String host) =>
    host == 'openrouter.ai' || host.endsWith('.openrouter.ai');
bool _isOfficialOpenAiHost(String host) => host == 'api.openai.com';

bool _modelReasons(StreamRequest req) {
  final meta = _metaOf(req);
  if (meta?.reasoning ?? false) return true;
  final id = normalizeModelId(req.model);
  return _openAiReasoningModel.hasMatch(id) ||
      id.contains('reasoner') ||
      id.contains('thinking');
}

_OpenAiChatCompat _chatCompat(StreamRequest req) {
  final host = _hostOf(req.provider);
  final official = _isOfficialOpenAiHost(host);
  final deepSeek = _isDeepSeekHost(host);
  final openRouter = _isOpenRouterHost(host);
  final reasoningModel = _modelReasons(req);
  return _OpenAiChatCompat(
    official: official,
    deepSeek: deepSeek,
    openRouter: openRouter,
    reasoningModel: reasoningModel,
    // Only OpenAI's own endpoint gets developer. Third-party chat templates
    // commonly reject it and every host accepts system.
    developerRole: official && reasoningModel,
    // DeepSeek and ordinary compatible endpoints do not promise the OpenAI
    // reasoning_effort field. Never send it there.
    reasoningEffort: official || openRouter,
    requiresReasoningContent: deepSeek,
    maxTokensField:
        official && reasoningModel ? 'max_completion_tokens' : 'max_tokens',
    streamOptions: official || openRouter || deepSeek,
  );
}

String? _chatEffort(StreamRequest req, _OpenAiChatCompat compat) {
  final effort = req.params.reasoning;
  if (effort == ReasoningEffort.auto) return null;
  if (!compat.reasoningModel && !compat.official) return null;
  if (effort == ReasoningEffort.off) {
    return compat.official && compat.reasoningModel ? 'none' : null;
  }
  if (!compat.reasoningEffort) return null;
  return effort.name;
}

String? _responsesEffort(StreamRequest req) {
  final effort = req.params.reasoning;
  if (effort == ReasoningEffort.auto) {
    return (_metaOf(req)?.reasoning ?? false) ? 'medium' : null;
  }
  if (effort == ReasoningEffort.off) {
    return (_metaOf(req)?.reasoning ?? false) ? 'none' : null;
  }
  return effort.name;
}

String? _clampPromptCacheKey(String? raw) {
  final value = raw?.trim() ?? '';
  if (value.isEmpty) return null;
  final runes = value.runes.toList();
  return String.fromCharCodes(runes.take(64));
}

Map<String, dynamic> _buildChatBody(
    StreamRequest req, List<ChatTurn> turns, String system) {
  final compat = _chatCompat(req);
  final body = <String, dynamic>{
    'model': req.model,
    'stream': true,
    'messages': openAiMessages(
      system,
      turns,
      instructionRole: compat.developerRole ? 'developer' : 'system',
      requiresReasoningContent: compat.requiresReasoningContent,
      targetKind: req.provider.kind,
      targetProviderId: req.provider.id,
      targetModelId: req.model,
    ),
  };
  if (compat.streamOptions) body['stream_options'] = {'include_usage': true};
  if (req.tools.isNotEmpty) body['tools'] = openAiTools(req.tools);
  if (compat.official) {
    final cacheKey = _clampPromptCacheKey(req.sessionId);
    if (cacheKey != null) body['prompt_cache_key'] = cacheKey;
  }

  final effort = _chatEffort(req, compat);
  if (compat.deepSeek && compat.reasoningModel) {
    body['thinking'] = {
      'type':
          req.params.reasoning == ReasoningEffort.off ? 'disabled' : 'enabled'
    };
  } else if (compat.openRouter && compat.reasoningModel) {
    if (effort != null) body['reasoning'] = {'effort': effort};
  } else if (effort != null) {
    body['reasoning_effort'] = effort;
  }

  final officialReasoning = compat.official && compat.reasoningModel;
  final deepSeekReasoning = compat.deepSeek && compat.reasoningModel;
  final sampling = (!officialReasoning && !deepSeekReasoning) || effort == 'none';
  final legacyTemperature = req.params.reasoning == ReasoningEffort.auto &&
      req.params.temperature == null;
  if ((sampling || (!officialReasoning && !deepSeekReasoning && legacyTemperature)) &&
      _hasTemperature(req))
    body['temperature'] = req.temperature;
  if (sampling && req.params.topP != null) body['top_p'] = req.params.topP;
  if (req.maxOutput > 0) body[compat.maxTokensField] = req.maxOutput;
  return applyExtraBody(req.provider, body);
}

Map<String, dynamic> _buildResponsesBody(
    StreamRequest req, List<ChatTurn> turns, String system) {
  final effort = _responsesEffort(req);
  final body = <String, dynamic>{
    'model': req.model,
    'stream': true,
    'store': false,
    'instructions': system,
    'input': responsesInput(
      turns,
      supportsToolImages: req.supportsVision,
      targetKind: req.provider.kind,
      targetProviderId: req.provider.id,
      targetModelId: req.model,
    ),
  };
  final cacheKey = _clampPromptCacheKey(req.sessionId);
  if (cacheKey != null) body['prompt_cache_key'] = cacheKey;
  if (req.tools.isNotEmpty) body['tools'] = responsesTools(req.tools);
  if (effort != null) {
    body['reasoning'] = {'effort': effort, 'summary': 'auto'};
    if (effort != 'none') body['include'] = ['reasoning.encrypted_content'];
  }

  final officialReasoning =
      _isOfficialOpenAiHost(_hostOf(req.provider)) && _modelReasons(req);
  final sampling = !officialReasoning || effort == 'none';
  final legacyTemperature = req.params.reasoning == ReasoningEffort.auto &&
      req.params.temperature == null;
  if ((sampling || (!officialReasoning && legacyTemperature)) &&
      _hasTemperature(req))
    body['temperature'] = req.temperature;
  if (sampling && req.params.topP != null) body['top_p'] = req.params.topP;
  if (req.maxOutput > 0)
    body['max_output_tokens'] = math.max(16, req.maxOutput);
  return applyExtraBody(req.provider, body);
}

final _claudeAdaptiveOnly = RegExp(
    r'^claude-(?:(?:opus|sonnet|haiku|fable|mythos)-)?(?:[5-9](?:-|$)|4-(?:[7-9]|\d{2})(?:-|$))');

int _anthropicThinkingBudget(StreamRequest req, int maxTokens) {
  final effort = req.params.reasoning;
  if (effort == ReasoningEffort.auto) {
    return (_metaOf(req)?.reasoning ?? false)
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

Map<String, dynamic> _buildAnthropicBody(
    StreamRequest req, List<ChatTurn> turns) {
  const cacheControl = {'type': 'ephemeral'};
  final meta = _metaOf(req);
  final catalogMax = meta?.maxOutput ?? 0;
  final maxTokens = req.maxOutput > 0
      ? req.maxOutput
      : (catalogMax == 0 ? 4096 : (catalogMax < 1024 ? 1024 : catalogMax));
  final adaptive = _claudeAdaptiveOnly.hasMatch(normalizeModelId(req.model));
  final sampling = !adaptive;
  final budget = adaptive ? 0 : _anthropicThinkingBudget(req, maxTokens);
  final body = <String, dynamic>{
    'model': req.model,
    'max_tokens': budget > 0 ? math.max(maxTokens, budget + 1024) : maxTokens,
    'messages': anthropicMessages(
      turns,
      supportsToolImages: req.supportsVision,
      cacheControl: cacheControl,
      targetKind: req.provider.kind,
      targetProviderId: req.provider.id,
      targetModelId: req.model,
    ),
    'stream': true,
  };
  if (req.system.trim().isNotEmpty) {
    body['system'] = [
      {'type': 'text', 'text': req.system, 'cache_control': cacheControl},
    ];
  }
  final topP = req.params.topP;
  if (sampling && budget == 0 && topP != null) {
    body['top_p'] = topP;
  } else if (sampling && budget == 0 && _hasTemperature(req)) {
    body['temperature'] = req.temperature;
  }
  if (adaptive && req.params.reasoning != ReasoningEffort.off) {
    body['thinking'] = {'type': 'adaptive'};
    final effort = switch (req.params.reasoning) {
      ReasoningEffort.low => 'low',
      ReasoningEffort.medium => 'medium',
      _ => 'high',
    };
    body['output_config'] = {'effort': effort};
  } else if (budget > 0)
    body['thinking'] = {'type': 'enabled', 'budget_tokens': budget};
  if (req.tools.isNotEmpty)
    body['tools'] = anthropicTools(req.tools, cacheControl: cacheControl);
  return applyExtraBody(req.provider, body);
}

bool _hasTemperature(StreamRequest req) =>
    req.params.temperature != null || req.temperature > 0;

Iterable<StreamChunk> _splitChunks(
    ({String reasoning, String text}) split) sync* {
  if (split.reasoning.isNotEmpty) yield StreamChunk.reasoning(split.reasoning);
  if (split.text.isNotEmpty) yield StreamChunk.text(split.text);
}

String _normalizeFinishReason(String? raw) {
  final reason = (raw ?? '').trim().toLowerCase();
  if (reason == 'max_tokens' || reason == 'max_output_tokens') return 'length';
  return reason;
}

class _ChatParser {
  final splitter = ThinkSplitter();

  Iterable<StreamChunk> parse(Map<String, dynamic> event) sync* {
    // OpenAI's usage chunk often carries `choices: []`, so it has to be read
    // before the choices check or it is silently dropped.
    final usage = event['usage'];
    if (usage is Map) {
      final promptDetails = usage['prompt_tokens_details'];
      final cached = promptDetails is Map
          ? (promptDetails['cached_tokens'] as num?)?.toInt() ?? 0
          : 0;
      final deepSeekCached =
          (usage['prompt_cache_hit_tokens'] as num?)?.toInt() ?? 0;
      final merged = TokenUsage(
        inputTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
        outputTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
        cacheReadTokens: cached > 0 ? cached : deepSeekCached,
      );
      if (!merged.isEmpty) yield StreamChunk.usage(merged);
    }
    final choices = event['choices'];
    if (choices is! List || choices.isEmpty) return;
    final choice = choices.first as Map;
    final finish = _normalizeFinishReason(choice['finish_reason'] as String?);
    if (finish.isNotEmpty) yield StreamChunk.finish(finish);
    final delta = choice['delta'];
    if (delta is! Map) return;
    // DeepSeek, llama.cpp and several gateways use different field names.
    final reasoning = delta['reasoning_content'] ??
        delta['reasoning'] ??
        delta['reasoning_text'];
    if (reasoning is String && reasoning.isNotEmpty)
      yield StreamChunk.reasoning(reasoning);
    final content = delta['content'];
    if (content is String && content.isNotEmpty)
      yield* _splitChunks(splitter.push(content));
  }

  Iterable<StreamChunk> flush() => _splitChunks(splitter.flush());
}

class _ResponseReasoning {
  final text = StringBuffer();
  bool streamed = false;
}

class _ResponsesParser {
  final Map<int, _ResponseReasoning> _open = {};

  Iterable<StreamChunk> parse(Map<String, dynamic> event) sync* {
    final type = event['type'] is String ? event['type'] as String : '';
    if (type == 'response.completed' || type == 'response.incomplete') {
      final response = event['response'];
      final usage = response is Map ? response['usage'] : null;
      if (usage is Map) {
        final details = usage['input_tokens_details'];
        final cached =
            details is Map ? (details['cached_tokens'] as num?)?.toInt() ?? 0 : 0;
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
          ? _normalizeFinishReason(details['reason'] as String?)
          : '';
      yield StreamChunk.finish(reason.isEmpty ? 'incomplete' : reason);
      return;
    }
    final index = (event['output_index'] as num?)?.toInt() ?? 0;
    final delta = event['delta'];
    if (type == 'response.reasoning_summary_text.delta' ||
        type == 'response.reasoning_text.delta') {
      if (delta is! String || delta.isEmpty) return;
      final state = _open.putIfAbsent(index, _ResponseReasoning.new);
      state.text.write(delta);
      state.streamed = true;
      yield StreamChunk.reasoning(delta, reasoningIndex: index);
      return;
    }
    if (type == 'response.reasoning_summary_part.done') {
      _open.putIfAbsent(index, _ResponseReasoning.new).text.write('\n\n');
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
    final state = _open.remove(index) ?? _ResponseReasoning.new();
    final summary = item['summary'];
    final content = item['content'];
    String joined(Object? parts) {
      if (parts is! List) return '';
      return [
        for (final part in parts)
          if (part is Map && part['text'] is String) part['text'] as String,
      ].join('\n\n');
    }

    final full = joined(summary).isNotEmpty ? joined(summary) : joined(content);
    final initial = !state.streamed && full.isNotEmpty ? full : '';
    yield StreamChunk.reasoning(
      initial,
      reasoningIndex: index,
      encrypted: item['encrypted_content'] as String?,
      itemId: item['id'] as String?,
    );
  }
}

class _AnthropicReasoning {
  _AnthropicReasoning({this.redacted});
  final String? redacted;
  final text = StringBuffer();
  final signature = StringBuffer();
}

class _AnthropicParser {
  final Map<int, _AnthropicReasoning> _open = {};

  Iterable<StreamChunk> parse(Map<String, dynamic> event) sync* {
    final type = event['type'];
    final index = (event['index'] as num?)?.toInt() ?? 0;
    if (type == 'message_start') {
      final message = event['message'];
      final usage = message is Map ? message['usage'] : null;
      if (usage is Map) {
        final merged = TokenUsage(
          inputTokens: (usage['input_tokens'] as num?)?.toInt() ?? 0,
          outputTokens: (usage['output_tokens'] as num?)?.toInt() ?? 0,
          cacheReadTokens:
              (usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0,
          cacheWriteTokens:
              (usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0,
        );
        if (!merged.isEmpty) yield StreamChunk.usage(merged);
      }
      return;
    }
    if (type == 'message_delta') {
      final usage = event['usage'];
      if (usage is Map) {
        final merged = TokenUsage(
          inputTokens: (usage['input_tokens'] as num?)?.toInt() ?? 0,
          outputTokens: (usage['output_tokens'] as num?)?.toInt() ?? 0,
          cacheReadTokens:
              (usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0,
          cacheWriteTokens:
              (usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0,
        );
        if (!merged.isEmpty) yield StreamChunk.usage(merged);
      }
      final delta = event['delta'];
      final reason = delta is Map
          ? _normalizeFinishReason(delta['stop_reason'] as String?)
          : '';
      if (reason.isNotEmpty) yield StreamChunk.finish(reason);
      return;
    }
    if (type == 'content_block_start') {
      final block = event['content_block'];
      if (block is! Map) return;
      if (block['type'] == 'thinking') {
        final state = _open.putIfAbsent(index, _AnthropicReasoning.new);
        final initial = block['thinking'];
        if (initial is String && initial.isNotEmpty) {
          state.text.write(initial);
          yield StreamChunk.reasoning(initial, reasoningIndex: index);
        }
        final signature = block['signature'];
        if (signature is String && signature.isNotEmpty)
          state.signature.write(signature);
      } else if (block['type'] == 'redacted_thinking') {
        final data = block['data'];
        if (data is String && data.isNotEmpty) {
          _open[index] = _AnthropicReasoning(redacted: data);
          yield StreamChunk.reasoning('[Reasoning redacted]',
              reasoningIndex: index, redacted: data);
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
        final signature = delta['signature'];
        if (signature is String && signature.isNotEmpty)
          state.signature.write(signature);
      }
      return;
    }
    if (type == 'content_block_stop') {
      final state = _open.remove(index);
      if (state == null || state.redacted != null || state.signature.isEmpty)
        return;
      yield StreamChunk.reasoning('',
          reasoningIndex: index, signature: state.signature.toString());
    }
  }
}

Stream<StreamChunk> _streamEvents(
  StreamRequest req,
  String url, {
  required Map<String, dynamic> body,
  required void Function(ToolAccumulator tools, Map<String, dynamic> event)
      feed,
  required Iterable<StreamChunk> Function(Map<String, dynamic> event) parse,
  Iterable<StreamChunk> Function()? flush,
}) async* {
  final apiKey = req.key.secret;
  final secrets = [apiKey];
  final net = req.net;
  final connectMs =
      net.totalMs > 0 ? math.min(net.connectMs, net.totalMs) : net.connectMs;
  final clock = Stopwatch()..start();
  final live = await postJson(
    withKeyInUrl(req.provider, url, apiKey),
    headers: authHeaders(req.provider, apiKey,
        settings: req.settings, sessionId: req.sessionId),
    body: body,
    timeout: Duration(milliseconds: connectMs),
    cancel: req.cancel,
    secrets: secrets,
  );
  final remaining = net.totalMs > 0
      ? Duration(milliseconds: net.totalMs) - clock.elapsed
      : Duration.zero;
  final tools = ToolAccumulator();
  try {
    if (net.totalMs > 0 && remaining <= Duration.zero) {
      if (req.cancel?.cancelled ?? false)
        throw const AiError(AiErrorKind.aborted, 'Stopped');
      throw const AiError(AiErrorKind.timeout, 'Request timed out');
    }
    await for (final event in readSse(
      live,
      firstEvent: Duration(milliseconds: net.firstEventMs),
      idle: Duration(milliseconds: net.idleMs),
      total: remaining,
      cancel: req.cancel,
    )) {
      final parsed = safeParse(event.data);
      if (parsed != null) {
        final error = streamErrorOf(parsed, secrets: secrets);
        if (error != null) throw error;
        if (parsed['type'] == 'response.failed') {
          final response = parsed['response'];
          if (response is Map<String, dynamic>) {
            final failure = streamErrorOf(response, secrets: secrets);
            if (failure != null) throw failure;
          }
          throw const AiError(
              AiErrorKind.server, 'The provider returned an error event');
        }
        if (parsed['type'] == 'error' || event.event == 'error') {
          throw const AiError(
              AiErrorKind.server, 'The provider returned an error event');
        }
        feed(tools, parsed);
        for (final chunk in parse(parsed)) {
          yield chunk;
        }
      } else if (event.event == 'error') {
        throw const AiError(
            AiErrorKind.server, 'The provider returned an error event');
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

ModelMeta? _metaOf(StreamRequest req) {
  for (final m in req.provider.models) {
    if (m.id == req.model) return m;
  }
  return null;
}

class _OpenAiChatAdapter implements ProviderAdapter {
  const _OpenAiChatAdapter();

  @override
  Stream<StreamChunk> stream(StreamRequest req) {
    final turns = makeTurns(req.messages);
    final parser = _ChatParser();
    return _streamEvents(
      req,
      joinUrl(req.provider.baseUrl, chatPathFor(req.provider)),
      body: _buildChatBody(req, turns, req.system),
      feed: (tools, event) => tools.feedOpenAi(event),
      parse: parser.parse,
      flush: parser.flush,
    );
  }
}

class _OpenAiResponsesAdapter implements ProviderAdapter {
  const _OpenAiResponsesAdapter();

  @override
  Stream<StreamChunk> stream(StreamRequest req) {
    final turns = makeTurns(req.messages);
    final parser = _ResponsesParser();
    return _streamEvents(
      req,
      joinUrl(req.provider.baseUrl, chatPathFor(req.provider)),
      body: _buildResponsesBody(req, turns, req.system),
      feed: (tools, event) => tools.feedResponses(event),
      parse: parser.parse,
    );
  }
}

class _AnthropicAdapter implements ProviderAdapter {
  const _AnthropicAdapter();

  @override
  Stream<StreamChunk> stream(StreamRequest req) {
    final turns = makeTurns(req.messages);
    final parser = _AnthropicParser();
    return _streamEvents(
      req,
      joinUrl(req.provider.baseUrl, chatPathFor(req.provider)),
      body: _buildAnthropicBody(req, turns),
      feed: (tools, event) => tools.feedAnthropic(event),
      parse: parser.parse,
    );
  }
}

ProviderAdapter adapterFor(ProviderKind kind) {
  // tests swap in a fake so chain behaviour can run without a network
  final override = adapterOverride;
  if (override != null) return override(kind);
  return switch (kind) {
    ProviderKind.anthropic => const _AnthropicAdapter(),
    ProviderKind.openaiResponses => const _OpenAiResponsesAdapter(),
    ProviderKind.openaiChat => const _OpenAiChatAdapter(),
  };
}

/// Seam used by the chain tests, production leaves this null.
ProviderAdapter Function(ProviderKind kind)? adapterOverride;

import 'dart:math' as math;

import 'adapter.dart';
import 'errors.dart';
import 'fetcher.dart';
import 'model_id.dart';
import 'provider_model.dart';
import 'sse.dart';
import 'tool_wire.dart';

Map<String, dynamic> _buildBody(StreamRequest req, List<ChatTurn> turns, String system) {
  final responses = req.provider.kind == ProviderKind.openaiResponses;
  final official = Uri.tryParse(req.provider.baseUrl.trim())?.host == 'api.openai.com';
  final effort = _openAiEffort(req, official: official, responses: responses);
  final body = <String, dynamic>{'model': req.model, 'stream': true};
  if (responses) {
    body['instructions'] = system;
    body['input'] = responsesInput(turns, supportsToolImages: req.supportsVision);
    if (req.tools.isNotEmpty) body['tools'] = responsesTools(req.tools);
    if (effort != null) body['reasoning'] = {'effort': effort};
  } else {
    body['messages'] = openAiMessages(system, turns, 'image_url');
    if (req.tools.isNotEmpty) body['tools'] = openAiTools(req.tools);
    if (effort != null) body['reasoning_effort'] = effort;
  }
  final defaultsToNone = _openAiOffModels.hasMatch(req.model) && !req.model.startsWith('gpt-5.5');
  final sampling = !official || !_openAiReasoningModel.hasMatch(req.model) ||
      effort == 'none' || (effort == null && defaultsToNone);
  final legacyTemperature = req.params.reasoning == ReasoningEffort.auto && req.params.temperature == null;
  if ((sampling || legacyTemperature) && _hasTemperature(req)) {
    body['temperature'] = req.temperature;
  }
  if (sampling && req.params.topP != null) body['top_p'] = req.params.topP;
  if (req.maxOutput > 0) {
    final limit = responses ? 'max_output_tokens' : 'max_tokens';
    body[limit] = req.maxOutput;
  }
  return applyExtraBody(req.provider, body);
}

final _openAiReasoningModel = RegExp(r'^(?:gpt-[56](?:[.-]|$)|o[134](?:-|$))');
final _openAiOffModels = RegExp(r'^gpt-5\.(?:1|2|4|5)(?:-\d{4}-\d{2}-\d{2})?$');
final _openAiHighOnly = RegExp(r'^(?:gpt-5-pro|o1-pro)(?:-|$)');

String? _openAiEffort(StreamRequest req, {required bool official, required bool responses}) {
  final effort = req.params.reasoning;
  if (effort == ReasoningEffort.auto) {
    return responses && official && (_metaOf(req)?.reasoning ?? false) ? 'medium' : null;
  }
  if (effort == ReasoningEffort.off) {
    return !official || _openAiOffModels.hasMatch(req.model) ? 'none' : null;
  }
  if (official && !_openAiReasoningModel.hasMatch(req.model) && !(_metaOf(req)?.reasoning ?? false)) {
    return null;
  }
  if (official && _openAiHighOnly.hasMatch(req.model) && effort != ReasoningEffort.high) return null;
  return effort.name;
}

bool _hasTemperature(StreamRequest req) => req.params.temperature != null || req.temperature > 0;

Iterable<StreamChunk> _splitChunks(({String reasoning, String text}) split) sync* {
  if (split.reasoning.isNotEmpty) yield StreamChunk.reasoning(split.reasoning);
  if (split.text.isNotEmpty) yield StreamChunk.text(split.text);
}

Iterable<StreamChunk> _parseOpenAiChat(Map<String, dynamic> event, ThinkSplitter splitter) sync* {
  final choices = event['choices'];
  if (choices is! List || choices.isEmpty) return;
  final delta = (choices.first as Map)['delta'];
  if (delta is! Map) return;
  // deepseek and friends use reasoning_content, openrouter uses reasoning
  final reasoning = delta['reasoning_content'] ?? delta['reasoning'];
  if (reasoning is String && reasoning.isNotEmpty) yield StreamChunk.reasoning(reasoning);
  final content = delta['content'];
  if (content is String && content.isNotEmpty) yield* _splitChunks(splitter.push(content));
}

Iterable<StreamChunk> _parseOpenAiResponses(Map<String, dynamic> event) sync* {
  final type = event['type'] is String ? event['type'] as String : '';
  final delta = event['delta'];
  if (delta is! String || delta.isEmpty) return;
  if (type.contains('reasoning')) {
    yield StreamChunk.reasoning(delta);
  } else if (type == 'response.output_text.delta' || type == 'response.refusal.delta') {
    yield StreamChunk.text(delta);
  }
}

Iterable<StreamChunk> _parseGemini(Map<String, dynamic> event) sync* {
  final candidates = event['candidates'];
  if (candidates is! List || candidates.isEmpty) return;
  final content = (candidates.first as Map)['content'];
  if (content is! Map) return;
  final parts = content['parts'];
  if (parts is! List) return;
  for (final part in parts) {
    if (part is! Map) continue;
    final value = part['text'];
    if (value is! String || value.isEmpty) continue;
    yield part['thought'] == true ? StreamChunk.reasoning(value) : StreamChunk.text(value);
  }
}

Iterable<StreamChunk> _parseAnthropic(Map<String, dynamic> event) sync* {
  final delta = event['delta'];
  switch (delta) {
    case {'type': 'thinking_delta', 'thinking': final String thinking} when thinking.isNotEmpty:
      yield StreamChunk.reasoning(thinking);
    case {'type': 'text_delta', 'text': final String text} when text.isNotEmpty:
      yield StreamChunk.text(text);
  }
}

Stream<StreamChunk> _streamEvents(
  StreamRequest req,
  String url, {
  required Map<String, dynamic> body,
  required void Function(ToolAccumulator tools, Map<String, dynamic> event) feed,
  required Iterable<StreamChunk> Function(Map<String, dynamic> event) parse,
  Iterable<StreamChunk> Function()? flush,
}) async* {
  final apiKey = req.key.secret;
  final secrets = [apiKey];
  final net = req.net;
  final connectMs = net.totalMs > 0 ? math.min(net.connectMs, net.totalMs) : net.connectMs;
  final clock = Stopwatch()..start();
  final live = await postJson(
    withKeyInUrl(req.provider, url, apiKey),
    headers: authHeaders(req.provider, apiKey, settings: req.settings, sessionId: req.sessionId),
    body: body,
    timeout: Duration(milliseconds: connectMs),
    cancel: req.cancel,
    secrets: secrets,
  );
  final remaining = net.totalMs > 0 ? Duration(milliseconds: net.totalMs) - clock.elapsed : Duration.zero;
  final tools = ToolAccumulator();
  try {
    if (net.totalMs > 0 && remaining <= Duration.zero) {
      if (req.cancel?.cancelled ?? false) throw const AiError(AiErrorKind.aborted, 'Stopped');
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
          throw const AiError(AiErrorKind.server, 'The provider returned an error event');
        }
        if (parsed['type'] == 'error' || event.event == 'error') {
          throw const AiError(AiErrorKind.server, 'The provider returned an error event');
        }
        feed(tools, parsed);
        for (final chunk in parse(parsed)) {
          yield chunk;
        }
      } else if (event.event == 'error') {
        throw const AiError(AiErrorKind.server, 'The provider returned an error event');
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
    final splitter = ThinkSplitter();
    return _streamEvents(
      req,
      joinUrl(req.provider.baseUrl, chatPathFor(req.provider)),
      body: _buildBody(req, turns, req.system),
      feed: (tools, event) => tools.feedOpenAi(event),
      parse: (event) => _parseOpenAiChat(event, splitter),
      flush: () => _splitChunks(splitter.flush()),
    );
  }
}

class _OpenAiResponsesAdapter implements ProviderAdapter {
  const _OpenAiResponsesAdapter();

  @override
  Stream<StreamChunk> stream(StreamRequest req) {
    final turns = makeTurns(req.messages);
    return _streamEvents(
      req,
      joinUrl(req.provider.baseUrl, chatPathFor(req.provider)),
      body: _buildBody(req, turns, req.system),
      feed: (tools, event) => tools.feedResponses(event),
      parse: _parseOpenAiResponses,
    );
  }
}

String _geminiUrl(StreamRequest req, String model) {
  final base = joinUrl(req.provider.baseUrl, chatPathFor(req.provider));
  final uri = Uri.tryParse(base);
  if (uri == null) return base;
  final segments = uri.pathSegments.toList();
  while (segments.lastOrNull == '') {
    segments.removeLast();
  }
  return uri.replace(
    pathSegments: [...segments, '$model:streamGenerateContent'],
    queryParameters: {...uri.queryParametersAll, 'alt': 'sse'},
  ).toString();
}

final _geminiThinkingLevels = RegExp(r'^gemini-[34](?:-|$)');

Map<String, dynamic>? _geminiThinking(StreamRequest req, String model) {
  final effort = req.params.reasoning;
  final id = normalizeModelId(model);
  if (effort == ReasoningEffort.off) return null;
  if (effort == ReasoningEffort.auto) {
    if (!(_metaOf(req)?.reasoning ?? false)) return null;
    return {if (!id.startsWith('gemini-2-5-')) 'thinkingLevel': 'high', 'includeThoughts': true};
  }
  if (!_geminiThinkingLevels.hasMatch(id) || id.contains('image')) return null;
  if (id.startsWith('gemini-3-pro') && effort == ReasoningEffort.medium) return null;
  return {'thinkingLevel': effort.name, 'includeThoughts': true};
}

class _GeminiAdapter implements ProviderAdapter {
  const _GeminiAdapter();

  @override
  Stream<StreamChunk> stream(StreamRequest req) {
    final turns = makeTurns(req.messages);
    final model = req.model.startsWith('models/') ? req.model.substring('models/'.length) : req.model;
    final body = <String, dynamic>{
      'systemInstruction': {
        'parts': [
          {'text': req.system}
        ]
      },
      'contents': geminiContents(turns, supportsToolImages: req.supportsVision),
    };
    final generationConfig = <String, dynamic>{};
    if (_hasTemperature(req)) generationConfig['temperature'] = req.temperature;
    if (req.maxOutput > 0) generationConfig['maxOutputTokens'] = req.maxOutput;
    if (req.params.topP != null) generationConfig['topP'] = req.params.topP;
    final thinking = _geminiThinking(req, model);
    if (thinking != null) generationConfig['thinkingConfig'] = thinking;
    if (generationConfig.isNotEmpty) body['generationConfig'] = generationConfig;
    if (req.tools.isNotEmpty) body['tools'] = geminiTools(req.tools);
    return _streamEvents(
      req,
      _geminiUrl(req, model),
      body: applyExtraBody(req.provider, body),
      feed: (tools, event) => tools.feedGemini(event),
      parse: _parseGemini,
    );
  }
}

final _claudeAdaptiveOnly = RegExp(r'^claude-(?:(?:opus|sonnet|haiku|fable|mythos)-)?(?:[5-9](?:-|$)|4-(?:[7-9]|\d{2})(?:-|$))');

int _anthropicThinkingBudget(StreamRequest req, int maxTokens) {
  if (req.tools.isNotEmpty) return 0;
  final effort = req.params.reasoning;
  if (effort == ReasoningEffort.auto) {
    return (_metaOf(req)?.reasoning ?? false) ? (maxTokens ~/ 2).clamp(1024, 8192).toInt() : 0;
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

class _AnthropicAdapter implements ProviderAdapter {
  const _AnthropicAdapter();

  @override
  Stream<StreamChunk> stream(StreamRequest req) {
    final turns = makeTurns(req.messages);
    final meta = _metaOf(req);
    final catalogMax = meta?.maxOutput ?? 0;
    final maxTokens =
        req.maxOutput > 0 ? req.maxOutput : (catalogMax == 0 ? 4096 : (catalogMax < 1024 ? 1024 : catalogMax));
    final sampling = !_claudeAdaptiveOnly.hasMatch(normalizeModelId(req.model));
    final budget = sampling ? _anthropicThinkingBudget(req, maxTokens) : 0;
    final body = <String, dynamic>{
      'model': req.model,
      'max_tokens': budget > 0 ? math.max(maxTokens, budget + 1024) : maxTokens,
      'system': req.system,
      'messages': anthropicMessages(turns, supportsToolImages: req.supportsVision),
      'stream': true,
    };
    final topP = req.params.topP;
    final useTopP = sampling && topP != null && (budget == 0 || topP >= 0.95);
    if (useTopP) body['top_p'] = topP;
    if (sampling && budget == 0 && !useTopP && _hasTemperature(req)) body['temperature'] = req.temperature;
    if (budget > 0) body['thinking'] = {'type': 'enabled', 'budget_tokens': budget};
    if (req.tools.isNotEmpty) body['tools'] = anthropicTools(req.tools);
    return _streamEvents(
      req,
      joinUrl(req.provider.baseUrl, chatPathFor(req.provider)),
      body: applyExtraBody(req.provider, body),
      feed: (tools, event) => tools.feedAnthropic(event),
      parse: _parseAnthropic,
    );
  }
}

ProviderAdapter adapterFor(ProviderKind kind) {
  // tests swap in a fake so chain behaviour can run without a network
  final override = adapterOverride;
  if (override != null) return override(kind);
  return switch (kind) {
    ProviderKind.gemini => const _GeminiAdapter(),
    ProviderKind.anthropic => const _AnthropicAdapter(),
    ProviderKind.openaiResponses => const _OpenAiResponsesAdapter(),
    ProviderKind.openaiChat => const _OpenAiChatAdapter(),
  };
}

/// Seam used by the chain tests, production leaves this null.
ProviderAdapter Function(ProviderKind kind)? adapterOverride;

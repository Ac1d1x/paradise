import 'adapter.dart';
import 'errors.dart';
import 'fetcher.dart';
import 'provider_model.dart';
import 'sse.dart';
import 'tool_wire.dart';

Map<String, dynamic> _buildBody(StreamRequest req, List<ChatTurn> turns, String system) {
  final body = <String, dynamic>{'model': req.model, 'stream': true};
  if (req.provider.kind == ProviderKind.openaiResponses) {
    body['instructions'] = system;
    body['input'] = responsesInput(turns);
    if (req.tools.isNotEmpty) body['tools'] = responsesTools(req.tools);
  } else {
    body['messages'] = openAiMessages(system, turns, 'image_url');
    if (req.tools.isNotEmpty) body['tools'] = openAiTools(req.tools);
  }
  if (req.temperature > 0) body['temperature'] = req.temperature;
  if (req.maxOutput > 0) {
    final limit = req.provider.kind == ProviderKind.openaiResponses ? 'max_output_tokens' : 'max_tokens';
    body[limit] = req.maxOutput;
  }
  return applyExtraBody(req.provider, body);
}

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
  if (type == 'error' || type == 'response.failed') {
    throw AiError(AiErrorKind.server, 'The provider returned an error event', 0);
  }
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
  final type = event['type'] is String ? event['type'] as String : '';
  if (type == 'error') {
    final error = event['error'];
    final message = error is Map && error['message'] is String
        ? error['message'] as String
        : 'The provider returned an error event';
    throw AiError(AiErrorKind.server, message, 0);
  }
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
  required Map<String, String> headers,
  required Map<String, dynamic> body,
  required void Function(ToolAccumulator tools, Map<String, dynamic> event) feed,
  required Iterable<StreamChunk> Function(Map<String, dynamic> event) parse,
  Iterable<StreamChunk> Function()? flush,
}) async* {
  final live = await postJson(url, headers: headers, body: body, cancel: req.cancel);
  final tools = ToolAccumulator();
  await for (final event in readSse(live, cancel: req.cancel)) {
    final parsed = safeParse(event.data);
    if (parsed == null) continue;
    feed(tools, parsed);
    for (final chunk in parse(parsed)) {
      yield chunk;
    }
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
      headers: authHeaders(req.provider, req.apiKey, settings: req.settings, sessionId: req.sessionId),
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
    final body = _buildBody(req, turns, req.system);
    // only first party openai accepts the effort field, gateways often reject it
    final meta = _metaOf(req);
    if (req.provider.id == 'openai' && (meta?.reasoning ?? false)) {
      body['reasoning'] = {'effort': 'medium'};
    }
    return _streamEvents(
      req,
      joinUrl(req.provider.baseUrl, chatPathFor(req.provider)),
      headers: authHeaders(req.provider, req.apiKey, settings: req.settings, sessionId: req.sessionId),
      body: body,
      feed: (tools, event) => tools.feedResponses(event),
      parse: _parseOpenAiResponses,
    );
  }
}

class _GeminiAdapter implements ProviderAdapter {
  const _GeminiAdapter();

  @override
  Stream<StreamChunk> stream(StreamRequest req) {
    final turns = makeTurns(req.messages);
    final base = chatPathFor(req.provider).replaceFirst(RegExp(r'/$'), '');
    final path = '$base/${Uri.encodeComponent(req.model)}:streamGenerateContent';
    // gemini carries the key in the query string when auth style is query key
    final url = withKeyInUrl('${joinUrl(req.provider.baseUrl, path)}?alt=sse', req.apiKey);
    final body = <String, dynamic>{
      'systemInstruction': {
        'parts': [
          {'text': req.system}
        ]
      },
      'contents': geminiContents(turns),
    };
    final generationConfig = <String, dynamic>{};
    if (req.temperature > 0) generationConfig['temperature'] = req.temperature;
    if (req.maxOutput > 0) generationConfig['maxOutputTokens'] = req.maxOutput;
    if (_metaOf(req)?.reasoning ?? false) {
      generationConfig['thinkingConfig'] = {'thinkingLevel': 'high', 'includeThoughts': true};
    }
    if (generationConfig.isNotEmpty) body['generationConfig'] = generationConfig;
    if (req.tools.isNotEmpty) body['tools'] = geminiTools(req.tools);
    return _streamEvents(
      req,
      url,
      headers: authHeaders(req.provider, req.provider.authStyle == AuthStyle.queryKey ? '' : req.apiKey,
          settings: req.settings, sessionId: req.sessionId),
      body: applyExtraBody(req.provider, body),
      feed: (tools, event) => tools.feedGemini(event),
      parse: _parseGemini,
    );
  }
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
    // thinking blocks would have to be replayed with every tool turn, so a
    // request that carries tools runs without extended thinking
    final wantsThinking = (meta?.reasoning ?? false) && req.tools.isEmpty;
    // budget must stay below max_tokens
    final budget = wantsThinking ? (maxTokens ~/ 2 < 1024 ? 1024 : (maxTokens ~/ 2 > 8192 ? 8192 : maxTokens ~/ 2)) : 0;
    final body = <String, dynamic>{
      'model': req.model,
      'max_tokens': wantsThinking ? (maxTokens < budget + 1024 ? budget + 1024 : maxTokens) : maxTokens,
      'system': req.system,
      'messages': anthropicMessages(turns),
      'stream': true,
    };
    if (req.temperature > 0 && !wantsThinking) body['temperature'] = req.temperature;
    if (budget > 0) body['thinking'] = {'type': 'enabled', 'budget_tokens': budget};
    if (req.tools.isNotEmpty) body['tools'] = anthropicTools(req.tools);
    return _streamEvents(
      req,
      joinUrl(req.provider.baseUrl, chatPathFor(req.provider)),
      headers: {
        ...authHeaders(req.provider, req.apiKey, settings: req.settings, sessionId: req.sessionId),
        'anthropic-version': '2023-06-01',
      },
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
    ProviderKind.openaiChat || ProviderKind.openaiCompatible => const _OpenAiChatAdapter(),
  };
}

/// Seam used by the chain tests, production leaves this null.
ProviderAdapter Function(ProviderKind kind)? adapterOverride;

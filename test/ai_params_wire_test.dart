import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/adapters.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/router.dart';
import 'package:paradise/data/ai/tool_wire.dart';

const _system = 'System prompt';

Future<Map<String, dynamic>> _body(
  ProviderKind kind, {
  String id = 'fixture',
  String host = 'relay.example',
  String model = 'demo',
  bool reasoning = true,
  ModelParams params = ModelParams.none,
  List<ToolSpec> tools = const [],
}) async {
  final provider = Provider.defaults(
    id: id, name: 'Fixture', kind: kind, baseUrl: 'https://$host/v1',
    models: [emptyModel(model).copyWith(reasoning: reasoning)],
  );
  late Map<String, dynamic> body;
  await http.runWithClient(
    () => adapterFor(kind).stream(StreamRequest(
      provider: provider,
      key: const ResolvedKey(id: 'test', label: 'Test', secret: 'wire-fixture-key'),
      model: model,
      system: _system,
      messages: const [],
      temperature: 0.7,
      maxOutput: 10000,
      params: params,
      tools: tools,
    )).drain<void>(),
    () => MockClient((request) async {
      body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response('data: [DONE]\n\n', 200, headers: {'content-type': 'text/event-stream'});
    }),
  );
  return body;
}

void main() {
  test('Chat auto keeps the legacy body, even with a reasoning model', () async {
    expect(await _body(ProviderKind.openaiChat, host: 'api.openai.com'), {
      'model': 'demo', 'stream': true,
      'messages': [{'role': 'system', 'content': _system}],
      'temperature': 0.7, 'max_tokens': 10000,
    });
  });

  test('Responses auto preserves the legacy body and selects effort by exact host', () async {
    const legacy = {
      'model': 'demo', 'stream': true, 'instructions': _system, 'input': [],
      'temperature': 0.7, 'max_output_tokens': 10000,
    };
    expect(await _body(ProviderKind.openaiResponses, host: 'api.openai.com'), {
      ...legacy, 'reasoning': {'effort': 'medium'},
    });
    expect(await _body(ProviderKind.openaiResponses, id: 'openai', host: 'api.openai.com.relay.example'), legacy);
    expect(await _body(ProviderKind.openaiResponses, host: 'api.openai.com', reasoning: false), legacy);
  });

  test('Gemini auto keeps the legacy high level and thought inclusion', () async {
    expect(await _body(ProviderKind.gemini, model: 'gemini-3-flash-preview'), {
      'systemInstruction': {'parts': [{'text': _system}]},
      'contents': [],
      'generationConfig': {
        'temperature': 0.7, 'maxOutputTokens': 10000,
        'thinkingConfig': {'thinkingLevel': 'high', 'includeThoughts': true},
      },
    });
  });

  test('Anthropic auto keeps the half-output budget and skips thinking with tools', () async {
    const model = 'claude-sonnet-4-20250514';
    expect(await _body(ProviderKind.anthropic, model: model), {
      'model': model, 'max_tokens': 10000, 'system': _system, 'messages': [], 'stream': true,
      'thinking': {'type': 'enabled', 'budget_tokens': 5000},
    });
    final withTools = await _body(ProviderKind.anthropic, tools: const [
      ToolSpec(name: 'lookup', description: 'Look up an entry', parameters: {}),
    ]);
    expect(withTools, isNot(contains('thinking')));
    expect(withTools['temperature'], 0.7);
    expect(withTools['tools'], isNotEmpty);
  });

  test('OpenAI wire fields use node overrides, including explicit zero temperature', () async {
    const params = ModelParams(temperature: 0, topP: 0.92, maxOutput: 2000, reasoning: ReasoningEffort.low);
    final chat = await _body(ProviderKind.openaiChat, params: params);
    expect(chat['reasoning_effort'], 'low');
    expect(chat['temperature'], 0);
    expect(chat['top_p'], 0.92);
    expect(chat['max_tokens'], 2000);

    final responses = await _body(ProviderKind.openaiResponses, params: params);
    expect(responses['reasoning'], {'effort': 'low'});
    expect(responses['temperature'], 0);
    expect(responses['top_p'], 0.92);
    expect(responses['max_output_tokens'], 2000);
    expect(responses, isNot(contains('max_tokens')));
  });

  test('OpenAI off uses none only where supported by official models', () async {
    const off = ModelParams(reasoning: ReasoningEffort.off, topP: 0.8);
    final supported = await _body(ProviderKind.openaiResponses, host: 'api.openai.com', model: 'gpt-5.1', params: off);
    expect(supported['reasoning'], {'effort': 'none'});
    expect(supported['top_p'], 0.8);
    final unsupported = await _body(ProviderKind.openaiResponses, host: 'api.openai.com', model: 'o3', params: off);
    expect(unsupported, isNot(contains('reasoning')));
    expect(unsupported, isNot(contains('top_p')));
  });

  test('Gemini writes generation parameters and verified reasoning levels', () async {
    for (final effort in [ReasoningEffort.low, ReasoningEffort.medium, ReasoningEffort.high, ReasoningEffort.off]) {
      final body = await _body(ProviderKind.gemini, model: 'gemini-3-flash-preview', params: ModelParams(
        temperature: 0.2, topP: 0.9, maxOutput: 2400, reasoning: effort,
      ));
      expect(body['generationConfig'], {
        'temperature': 0.2, 'topP': 0.9, 'maxOutputTokens': 2400,
        if (effort != ReasoningEffort.off) 'thinkingConfig': {'thinkingLevel': effort.name, 'includeThoughts': true},
      });
    }
    for (final model in ['gemini-2.5-pro', 'gemini-3-pro-preview']) {
      final body = await _body(ProviderKind.gemini, model: model, params: const ModelParams(reasoning: ReasoningEffort.medium));
      expect(body['generationConfig'], isNot(contains('thinkingConfig')));
    }
  });

  test('Anthropic manual budgets honor maxOutput, and off omits thinking', () async {
    for (final entry in const {ReasoningEffort.low: 1024, ReasoningEffort.medium: 4096, ReasoningEffort.high: 8192}.entries) {
      final body = await _body(ProviderKind.anthropic, params: ModelParams(topP: 0.97, reasoning: entry.key));
      expect(body['thinking'], {'type': 'enabled', 'budget_tokens': entry.value});
      expect(body['top_p'], 0.97);
      expect(body, isNot(contains('temperature')));
    }
    final capped = await _body(ProviderKind.anthropic, params: const ModelParams(maxOutput: 3000, topP: 0.8, reasoning: ReasoningEffort.high));
    expect(capped['max_tokens'], 3000);
    expect(capped['thinking'], {'type': 'enabled', 'budget_tokens': 1975});
    expect(capped, isNot(contains('top_p')));

    final tooSmall = await _body(ProviderKind.anthropic, params: const ModelParams(maxOutput: 2048, reasoning: ReasoningEffort.low));
    expect(tooSmall['max_tokens'], 2048);
    expect(tooSmall, isNot(contains('thinking')));

    final off = await _body(ProviderKind.anthropic, params: const ModelParams(temperature: 0.3, reasoning: ReasoningEffort.off));
    expect(off['temperature'], 0.3);
    expect(off, isNot(contains('thinking')));

    final topP = await _body(ProviderKind.anthropic, params: const ModelParams(topP: 0.8, reasoning: ReasoningEffort.off));
    expect(topP['top_p'], 0.8);
    expect(topP, isNot(contains('temperature')));

    final adaptive = await _body(ProviderKind.anthropic, model: 'claude-opus-4-7', params: const ModelParams(reasoning: ReasoningEffort.medium));
    expect(adaptive, isNot(contains('thinking')));
  });
}

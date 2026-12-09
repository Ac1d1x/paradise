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
  String? sessionId,
}) async {
  final provider = Provider.defaults(
    id: id,
    name: 'Fixture',
    kind: kind,
    baseUrl: 'https://$host/v1',
    models: [emptyModel(model).copyWith(reasoning: reasoning)],
  );
  late Map<String, dynamic> body;
  await http.runWithClient(
    () => adapterFor(kind)
        .stream(StreamRequest(
          provider: provider,
          key: const ResolvedKey(
              id: 'test', label: 'Test', secret: 'wire-fixture-key'),
          model: model,
          system: _system,
          messages: const [],
          temperature: 0.7,
          maxOutput: 10000,
          params: params,
          tools: tools,
          sessionId: sessionId,
        ))
        .drain<void>(),
    () => MockClient((request) async {
      body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response('data: [DONE]\n\n', 200,
          headers: {'content-type': 'text/event-stream'});
    }),
  );
  return body;
}

void main() {
  test('generic Chat keeps system, max_tokens and sampling', () async {
    expect(await _body(ProviderKind.openaiChat), {
      'model': 'demo',
      'stream': true,
      'messages': [
        {'role': 'system', 'content': _system}
      ],
      'temperature': 0.7,
      'max_tokens': 10000,
    });
  });

  test('DeepSeek never receives reasoning_effort or unsupported sampling',
      () async {
    final body = await _body(
      ProviderKind.openaiChat,
      host: 'api.deepseek.com',
      model: 'deepseek-reasoner',
      params: const ModelParams(reasoning: ReasoningEffort.high),
    );
    expect(body['messages'], [
      {'role': 'system', 'content': _system}
    ]);
    expect(body['thinking'], {'type': 'enabled'});
    expect(body['max_tokens'], 10000);
    expect(body['stream_options'], {'include_usage': true});
    expect(body, isNot(contains('reasoning_effort')));
    expect(body, isNot(contains('max_completion_tokens')));
    expect(body, isNot(contains('temperature')));
    expect(body, isNot(contains('top_p')));
  });

  test('official OpenAI reasoning uses developer and max_completion_tokens',
      () async {
    final body = await _body(
      ProviderKind.openaiChat,
      host: 'api.openai.com',
      model: 'gpt-5.1',
    );
    expect(body['messages'], [
      {'role': 'developer', 'content': _system}
    ]);
    expect(body['max_completion_tokens'], 10000);
    expect(body['stream_options'], {'include_usage': true});
    expect(body, isNot(contains('max_tokens')));
    expect(body, isNot(contains('temperature')));
  });

  test('OpenRouter reasoning uses the nested effort object', () async {
    final body = await _body(
      ProviderKind.openaiChat,
      host: 'openrouter.ai',
      model: 'deepseek/deepseek-r1',
      params: const ModelParams(reasoning: ReasoningEffort.medium),
    );
    expect(body['reasoning'], {'effort': 'medium'});
    expect(body, isNot(contains('reasoning_effort')));
  });

  test('Responses always stores nothing and replays encrypted reasoning',
      () async {
    final auto = await _body(
      ProviderKind.openaiResponses,
      host: 'api.openai.com',
      model: 'gpt-5.1',
      sessionId: 'conversation-42',
    );
    expect(auto['store'], isFalse);
    expect(auto['prompt_cache_key'], 'conversation-42');
    expect(auto['reasoning'], {'effort': 'medium', 'summary': 'auto'});
    expect(auto['include'], ['reasoning.encrypted_content']);
    expect(auto['max_output_tokens'], 10000);
    expect(auto['instructions'], _system);
    expect(auto, isNot(contains('temperature')));

    final explicit = await _body(
      ProviderKind.openaiResponses,
      params: const ModelParams(
          temperature: 0,
          topP: 0.92,
          maxOutput: 2000,
          reasoning: ReasoningEffort.low),
    );
    expect(explicit['reasoning'], {'effort': 'low', 'summary': 'auto'});
    expect(explicit['include'], ['reasoning.encrypted_content']);
    expect(explicit['temperature'], 0);
    expect(explicit['top_p'], 0.92);
    expect(explicit['max_output_tokens'], 2000);
    expect(explicit, isNot(contains('max_tokens')));
  });

  test('Responses off is none when the model is reasoning', () async {
    final body = await _body(
      ProviderKind.openaiResponses,
      host: 'api.openai.com',
      model: 'gpt-5.1',
      params: const ModelParams(reasoning: ReasoningEffort.off, topP: 0.8),
    );
    expect(body['reasoning'], {'effort': 'none', 'summary': 'auto'});
    expect(body, isNot(contains('include')));
    expect(body['top_p'], 0.8);
  });

  test('Anthropic emits three cache breakpoints and keeps thinking with tools',
      () async {
    const model = 'claude-sonnet-4-20250514';
    final auto = await _body(ProviderKind.anthropic, model: model);
    expect(auto['max_tokens'], 10000);
    expect(auto['system'], [
      {'type': 'text', 'text': _system, 'cache_control': {'type': 'ephemeral'}}
    ]);
    expect(auto['thinking'], {'type': 'enabled', 'budget_tokens': 5000});
    expect(auto, isNot(contains('temperature')));

    final withTools = await _body(
      ProviderKind.anthropic,
      model: model,
      tools: const [
        ToolSpec(
            name: 'lookup', description: 'Look up an entry', parameters: {}),
      ],
    );
    expect(withTools['thinking'], {'type': 'enabled', 'budget_tokens': 5000});
    expect(withTools['tools'], [
      {
        'name': 'lookup',
        'description': 'Look up an entry',
        'input_schema': {},
        'cache_control': {'type': 'ephemeral'},
      }
    ]);
  });

  test('Anthropic budgets honor maxOutput and drop incompatible sampling',
      () async {
    for (final entry in const {
      ReasoningEffort.low: 1024,
      ReasoningEffort.medium: 4096,
      ReasoningEffort.high: 8192,
    }.entries) {
      final body = await _body(
        ProviderKind.anthropic,
        params: ModelParams(topP: 0.97, reasoning: entry.key),
      );
      expect(body['thinking'],
          {'type': 'enabled', 'budget_tokens': entry.value});
      expect(body, isNot(contains('top_p')));
      expect(body, isNot(contains('temperature')));
    }
    final capped = await _body(
      ProviderKind.anthropic,
      params: const ModelParams(
          maxOutput: 3000,
          topP: 0.8,
          reasoning: ReasoningEffort.high),
    );
    expect(capped['max_tokens'], 3000);
    expect(capped['thinking'], {'type': 'enabled', 'budget_tokens': 1975});
    expect(capped, isNot(contains('top_p')));

    final tooSmall = await _body(
      ProviderKind.anthropic,
      params: const ModelParams(
          maxOutput: 2048, reasoning: ReasoningEffort.low),
    );
    expect(tooSmall['max_tokens'], 2048);
    expect(tooSmall, isNot(contains('thinking')));

    final off = await _body(
      ProviderKind.anthropic,
      params: const ModelParams(
          temperature: 0.3, reasoning: ReasoningEffort.off),
    );
    expect(off['temperature'], 0.3);
    expect(off, isNot(contains('thinking')));

    final adaptive = await _body(
      ProviderKind.anthropic,
      model: 'claude-opus-4-7',
      params: const ModelParams(reasoning: ReasoningEffort.medium),
    );
    expect(adaptive['thinking'], {'type': 'adaptive'});
    expect(adaptive['output_config'], {'effort': 'medium'});
    expect(adaptive, isNot(contains('temperature')));
    expect(adaptive, isNot(contains('top_p')));
  });
}

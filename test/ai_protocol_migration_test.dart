import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/adapters.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/router.dart';
import 'package:paradise/data/ai/tool_wire.dart';
import 'package:paradise/data/ai_config.dart';

Future<Map<String, dynamic>> _body(
  ProviderKind kind, {
  String id = 'fixture',
  String host = 'relay.example',
  String model = 'demo',
  List<ChatTurn> messages = const [],
  List<ToolSpec> tools = const [],
  bool supportsVision = false,
}) async {
  final provider = Provider.defaults(
    id: id,
    name: id,
    kind: kind,
    baseUrl: 'https://$host/v1',
    models: [emptyModel(model).copyWith(reasoning: true)],
  );
  late Map<String, dynamic> body;
  await http.runWithClient(
    () => adapterFor(kind)
        .stream(StreamRequest(
          provider: provider,
          key: const ResolvedKey(
              id: 'test', label: 'Test', secret: 'wire-fixture-key'),
          model: model,
          system: 'System prompt',
          messages: messages,
          temperature: 0.7,
          maxOutput: 4096,
          tools: tools,
          supportsVision: supportsVision,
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
  test('old Gemini settings load as an OpenAI-compatible provider', () {
    expect(providerKindOf('gemini'), ProviderKind.openaiChat);
    expect(authStyleOf('x-goog-api-key'), AuthStyle.bearer);
    final settings = sanitizeAiSettings({
      'providers': [
        {
          'id': 'old-gemini',
          'name': 'Old Gemini',
          'kind': 'gemini',
          'baseUrl': 'https://generativelanguage.googleapis.com/v1beta',
          'chatPath': '/models',
          'authStyle': 'x-goog-api-key',
        }
      ],
      'chain': [
        {'id': 'n', 'providerId': 'old-gemini', 'modelId': 'gemini-2.5-pro'}
      ],
    });
    final provider = settings.providers.single;
    expect(provider.kind, ProviderKind.openaiChat);
    expect(provider.authStyle, AuthStyle.bearer);
    expect(provider.baseUrl,
        'https://generativelanguage.googleapis.com/v1beta/openai');
    expect(provider.chatPath, '/chat/completions');
    expect(settings.chain.single.providerId, 'old-gemini');
    expect(defaultAiSettings().providers.map((p) => p.id),
        isNot(contains('gemini')));
  });

  test('DeepSeek replays reasoning_content only for the same provider/model',
      () async {
    final same = await _body(
      ProviderKind.openaiChat,
      id: 'deepseek',
      host: 'api.deepseek.com',
      model: 'deepseek-reasoner',
      messages: const [
        ChatTurn('assistant', [
          ReasoningPart(
            'plan',
            providerKind: ProviderKind.openaiChat,
            sourceProvider: 'deepseek',
            sourceModel: 'deepseek-reasoner',
          ),
          ToolCallPart(id: 'call-1', name: 'lookup', args: {'q': 'oak'}),
        ]),
        ChatTurn('tool', [
          ToolResultPart(callId: 'call-1', name: 'lookup', result: 'leaf')
        ]),
      ],
    );
    final assistant = (same['messages'] as List)[1] as Map;
    expect(assistant['reasoning_content'], 'plan');
    expect(assistant['tool_calls'], isNotEmpty);
    expect(same, isNot(contains('reasoning_effort')));

    final crossed = await _body(
      ProviderKind.openaiChat,
      id: 'deepseek',
      host: 'api.deepseek.com',
      model: 'deepseek-reasoner',
      messages: const [
        ChatTurn('assistant', [
          ReasoningPart(
            'plan',
            providerKind: ProviderKind.anthropic,
            sourceProvider: 'anthropic',
            sourceModel: 'claude',
          ),
          ToolCallPart(id: 'call-1', name: 'lookup', args: {}),
        ]),
      ],
    );
    final crossedAssistant = (crossed['messages'] as List)[1] as Map;
    expect(crossedAssistant['reasoning_content'], '');
  });

  test('Responses replays encrypted reasoning and image tool output', () async {
    const image = ImagePart('AAAA', 'image/png', pixelWidth: 1, pixelHeight: 1);
    final body = await _body(
      ProviderKind.openaiResponses,
      id: 'openai',
      host: 'api.openai.com',
      model: 'gpt-5.1',
      supportsVision: true,
      messages: const [
        ChatTurn('assistant', [
          ReasoningPart(
            'summary',
            encrypted: 'cipher',
            itemId: 'rs_1',
            providerKind: ProviderKind.openaiResponses,
            sourceProvider: 'openai',
            sourceModel: 'gpt-5.1',
          ),
          ToolCallPart(id: 'call-1', name: 'lookup', args: {'q': 'oak'}),
        ]),
        ChatTurn('tool', [
          ToolResultPart(
              callId: 'call-1',
              name: 'lookup',
              result: 'leaf',
              images: [image])
        ]),
      ],
    );
    expect(body['store'], isFalse);
    expect(body['input'], [
      {
        'type': 'reasoning',
        'id': 'rs_1',
        'encrypted_content': 'cipher',
        'summary': [
          {'type': 'summary_text', 'text': 'summary'}
        ],
      },
      {
        'type': 'function_call',
        'call_id': 'call-1',
        'name': 'lookup',
        'arguments': '{"q":"oak"}',
      },
      {
        'type': 'function_call_output',
        'call_id': 'call-1',
        'output': [
          {'type': 'input_text', 'text': 'leaf'},
          {
            'type': 'input_image',
            'detail': 'auto',
            'image_url': 'data:image/png;base64,AAAA',
          },
        ],
      },
    ]);

    final crossed = await _body(
      ProviderKind.openaiResponses,
      id: 'openai',
      host: 'api.openai.com',
      model: 'gpt-5.1',
      messages: const [
        ChatTurn('assistant', [
          ReasoningPart(
            'summary',
            encrypted: 'cipher',
            itemId: 'rs_1',
            providerKind: ProviderKind.openaiResponses,
            sourceProvider: 'openai',
            sourceModel: 'other-model',
          ),
        ]),
      ],
    );
    expect(jsonEncode(crossed['input']), isNot(contains('reasoning')));
  });

  test('Anthropic replays signed thinking and merges adjacent user turns',
      () async {
    final body = await _body(
      ProviderKind.anthropic,
      id: 'anthropic',
      host: 'api.anthropic.com',
      model: 'claude-sonnet-4-20250514',
      messages: const [
        ChatTurn('assistant', [
          ReasoningPart(
            'plan',
            signature: 'sig-1',
            providerKind: ProviderKind.anthropic,
            sourceProvider: 'anthropic',
            sourceModel: 'claude-sonnet-4-20250514',
          ),
          ToolCallPart(id: 'call-1', name: 'lookup', args: {'q': 'oak'}),
        ]),
        ChatTurn('tool', [
          ToolResultPart(callId: 'call-1', name: 'lookup', result: 'leaf')
        ]),
        ChatTurn('user', [TextPart('again')]),
        ChatTurn('user', [TextPart('and again')]),
      ],
    );
    final messages = body['messages'] as List;
    expect(messages, hasLength(2));
    expect(messages.first, {
      'role': 'assistant',
      'content': [
        {'type': 'thinking', 'thinking': 'plan', 'signature': 'sig-1'},
        {'type': 'tool_use', 'id': 'call-1', 'name': 'lookup', 'input': {'q': 'oak'}},
      ],
    });
    final user = messages.last as Map;
    expect(user['role'], 'user');
    expect(user['content'], [
      {
        'type': 'tool_result',
        'tool_use_id': 'call-1',
        'content': 'leaf',
      },
      {'type': 'text', 'text': 'again'},
      {'type': 'text', 'text': 'and again', 'cache_control': {'type': 'ephemeral'}},
    ]);

    final unsigned = await _body(
      ProviderKind.anthropic,
      id: 'anthropic',
      host: 'api.anthropic.com',
      model: 'claude-sonnet-4-20250514',
      messages: const [
        ChatTurn('assistant', [
          ReasoningPart(
            'plan',
            providerKind: ProviderKind.anthropic,
            sourceProvider: 'anthropic',
            sourceModel: 'claude-sonnet-4-20250514',
          ),
          TextPart('visible'),
        ]),
      ],
    );
    expect(jsonEncode(unsigned['messages']), isNot(contains('thinking')));

    final redacted = await _body(
      ProviderKind.anthropic,
      id: 'anthropic',
      host: 'api.anthropic.com',
      model: 'claude-sonnet-4-20250514',
      messages: const [
        ChatTurn('assistant', [
          ReasoningPart(
            '[Reasoning redacted]',
            redacted: 'opaque',
            providerKind: ProviderKind.anthropic,
            sourceProvider: 'anthropic',
            sourceModel: 'claude-sonnet-4-20250514',
          ),
          TextPart('visible'),
        ]),
      ],
    );
    final content = (redacted['messages'] as List).single['content'] as List;
    final first = content.first as Map;
    expect(first['type'], 'redacted_thinking');
    expect(first['data'], 'opaque');
    expect(
        content,
        contains(predicate(
            (block) => block is Map && block['text'] == 'visible')));
  });
}

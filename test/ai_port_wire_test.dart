import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/adapters.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/image_gen.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/router.dart';
import 'package:paradise/data/ai/speech.dart';
import 'package:paradise/data/ai/tool_wire.dart';

Map<String, dynamic> _chatDelta(Map<String, dynamic> delta) => {
      'choices': [
        {'delta': delta},
      ],
    };

const _key = ResolvedKey(
    id: 'fixture', label: 'Fixture', secret: 'test-key-echoed-by-provider');

Future<
    ({
      Map<String, dynamic> requestBody,
      Uri uri,
      Map<String, List<String>> headers,
      List<StreamChunk> chunks
    })> _roundTrip(
  ProviderKind kind,
  List<Map<String, dynamic>> events, {
  List<ChatTurn> messages = const [],
  AuthStyle authStyle = AuthStyle.bearer,
  String model = 'demo',
  String? chatPath,
  bool supportsVision = false,
  String? sessionId,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  late Map<String, dynamic> requestBody;
  late Uri uri;
  final headers = <String, List<String>>{};
  server.listen((request) async {
    uri = request.uri;
    request.headers.forEach((name, values) => headers[name] = values);
    requestBody = jsonDecode(await utf8.decoder.bind(request).join())
        as Map<String, dynamic>;
    request.response.headers.contentType = ContentType('text', 'event-stream');
    for (final event in events) {
      request.response.write('data: ${jsonEncode(event)}\n\n');
    }
    await request.response.close();
  });

  final provider = Provider.defaults(
    id: 'fixture',
    name: 'Fixture',
    kind: kind,
    baseUrl: 'http://127.0.0.1:${server.port}/v1',
    authStyle: authStyle,
    chatPath: chatPath,
  );
  final chunks = await adapterFor(kind)
      .stream(StreamRequest(
        provider: provider,
        key: _key,
        model: model,
        system: 'System prompt',
        messages: messages,
        temperature: 0,
        maxOutput: 256,
        supportsVision: supportsVision,
        sessionId: sessionId,
      ))
      .toList();
  return (requestBody: requestBody, uri: uri, headers: headers, chunks: chunks);
}

void main() {
  test('three protocols normalize their truncation finish reason', () async {
    final cases = <ProviderKind, Map<String, dynamic>>{
      ProviderKind.openaiChat: {
        'choices': [
          {
            'delta': {'content': 'cut'},
            'finish_reason': 'length',
          },
        ],
      },
      ProviderKind.openaiResponses: {
        'type': 'response.incomplete',
        'response': {
          'incomplete_details': {'reason': 'max_output_tokens'},
        },
      },
      ProviderKind.anthropic: {
        'type': 'message_delta',
        'delta': {'stop_reason': 'max_tokens'},
      },
    };
    for (final entry in cases.entries) {
      final result = await _roundTrip(entry.key, [entry.value]);
      expect(
        result.chunks.where((chunk) => chunk.isFinish).single.finishReason,
        'length',
        reason: entry.key.name,
      );
    }
  });

  test(
      'Chat Completions keeps mixed reasoning and text and flushes a literal tag prefix',
      () async {
    final result = await _roundTrip(ProviderKind.openaiChat, [
      _chatDelta({'reasoning_content': 'plan', 'content': 'answer <'}),
    ]);

    expect(result.requestBody['max_tokens'], 256);
    expect(
        result.chunks
            .where((chunk) => chunk.isReasoning)
            .map((chunk) => chunk.delta),
        ['plan']);
    expect(
        result.chunks
            .where((chunk) => chunk.isText)
            .map((chunk) => chunk.delta)
            .join(),
        'answer <');
  });

  test('Responses sends its token limit and keeps typed history in tool order',
      () async {
    final result = await _roundTrip(
      ProviderKind.openaiResponses,
      [
        {'type': 'response.output_text.delta', 'delta': 'Done'},
        {
          'type': 'response.output_item.done',
          'item': {
            'type': 'function_call',
            'call_id': 'next',
            'name': 'lookup',
            'arguments': '{"term":"cat"}'
          },
        },
      ],
      messages: const [
        ChatTurn('user',
            [TextPart('Identify this.'), ImagePart('AAAA', 'image/png')]),
        ChatTurn('assistant', [
          TextPart('Let me check.'),
          ToolCallPart(id: 'lookup-1', name: 'lookup', args: {'term': 'tree'}),
          TextPart('Still checking.'),
        ]),
        ChatTurn('tool', [
          ToolResultPart(callId: 'lookup-1', name: 'lookup', result: 'oak')
        ]),
      ],
    );

    expect(result.requestBody['max_output_tokens'], 256);
    expect(result.requestBody, isNot(contains('max_tokens')));
    expect(result.requestBody['input'], [
      {
        'role': 'user',
        'content': [
          {'type': 'input_text', 'text': 'Identify this.'},
          {'type': 'input_image', 'image_url': 'data:image/png;base64,AAAA'},
        ],
      },
      {
        'role': 'assistant',
        'content': [
          {'type': 'output_text', 'text': 'Let me check.'},
        ],
      },
      {
        'type': 'function_call',
        'call_id': 'lookup-1',
        'name': 'lookup',
        'arguments': '{"term":"tree"}'
      },
      {
        'role': 'assistant',
        'content': [
          {'type': 'output_text', 'text': 'Still checking.'},
        ],
      },
      {'type': 'function_call_output', 'call_id': 'lookup-1', 'output': 'oak'},
    ]);
    expect(result.chunks.map((chunk) => chunk.toString()),
        ['t:Done', 'tool:lookup']);
    expect(result.chunks.last.call?.args, {'term': 'cat'});
  });

  test('Responses keeps reasoning item id and encrypted content', () async {
    final result = await _roundTrip(ProviderKind.openaiResponses, [
      {
        'type': 'response.reasoning_summary_text.delta',
        'output_index': 0,
        'delta': 'think',
      },
      {
        'type': 'response.output_item.done',
        'output_index': 0,
        'item': {
          'type': 'reasoning',
          'id': 'rs_1',
          'encrypted_content': 'cipher',
          'summary': [
            {'type': 'summary_text', 'text': 'think'}
          ],
        },
      },
    ]);

    final reasoning = result.chunks.where((chunk) => chunk.isReasoning).toList();
    expect(reasoning.map((chunk) => chunk.delta), ['think', '']);
    expect(reasoning.last.itemId, 'rs_1');
    expect(reasoning.last.encrypted, 'cipher');
  });

  test('tool-result images follow each protocol, and Chat falls back to text',
      () async {
    const image = ImagePart('AAAA', 'image/png', pixelWidth: 1, pixelHeight: 1);
    const messages = [
      ChatTurn('tool', [
        ToolResultPart(
            callId: 'view-1',
            name: 'view_image',
            result: 'paradise://workspace/a.png',
            images: [image]),
      ]),
    ];

    final chat = await _roundTrip(ProviderKind.openaiChat, [],
        messages: messages, supportsVision: true);
    final chatTool = (chat.requestBody['messages'] as List).last as Map;
    expect(chatTool['role'], 'tool');
    expect(chatTool['content'], 'paradise://workspace/a.png');
    expect(jsonEncode(chat.requestBody), isNot(contains('AAAA')));

    final responses = await _roundTrip(ProviderKind.openaiResponses, [],
        messages: messages, supportsVision: true);
    expect((responses.requestBody['input'] as List).last, {
      'type': 'function_call_output',
      'call_id': 'view-1',
      'output': [
        {'type': 'input_text', 'text': 'paradise://workspace/a.png'},
        {
          'type': 'input_image',
          'detail': 'auto',
          'image_url': 'data:image/png;base64,AAAA'
        },
      ],
    });
    final responsesText = await _roundTrip(ProviderKind.openaiResponses, [],
        messages: messages);
    expect((responsesText.requestBody['input'] as List).last, {
      'type': 'function_call_output',
      'call_id': 'view-1',
      'output': 'paradise://workspace/a.png',
    });

    final anthropic = await _roundTrip(ProviderKind.anthropic, [],
        messages: messages, supportsVision: true);
    expect((anthropic.requestBody['messages'] as List).single, {
      'role': 'user',
      'content': [
        {
          'type': 'tool_result',
          'tool_use_id': 'view-1',
          'content': [
            {'type': 'text', 'text': 'paradise://workspace/a.png'},
            {
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/png',
                'data': 'AAAA'
              }
            },
          ],
          'cache_control': {'type': 'ephemeral'},
        }
      ],
    });
    final anthropicText = await _roundTrip(ProviderKind.anthropic, [],
        messages: messages);
    expect((anthropicText.requestBody['messages'] as List).single, {
      'role': 'user',
      'content': [
        {
          'type': 'tool_result',
          'tool_use_id': 'view-1',
          'content': 'paradise://workspace/a.png',
          'cache_control': {'type': 'ephemeral'},
        }
      ],
    });

  });

  test(
      'Responses sends prompt cache and session affinity headers',
      () async {
    final result = await _roundTrip(
      ProviderKind.openaiResponses,
      [],
      model: 'gpt-5.1',
      chatPath: '/responses?tenant=oak',
      sessionId: 'conversation-42',
    );
    expect(result.uri.path, '/v1/responses');
    expect(result.requestBody['prompt_cache_key'], 'conversation-42');
    expect(result.requestBody['store'], isFalse);
    expect(result.headers['session-id'], ['conversation-42']);
    expect(result.headers['x-client-request-id'], ['conversation-42']);
  });

  test('custom Chat still supports explicit query auth',
      () async {
    for (final kind in [ProviderKind.openaiChat]) {
      final result = await _roundTrip(kind, [],
          authStyle: AuthStyle.queryKey,
          chatPath: '/bridge?tenant=oak&key=stale');
      expect(result.uri.queryParametersAll['key'], [_key.secret]);
      expect(result.uri.queryParameters['tenant'], 'oak');
      expect(result.headers, isNot(contains('authorization')));
    }
  });

  for (final kind in ProviderKind.values) {
    test(
        '${kind.name} surfaces and redacts a 200 SSE error before shortening it',
        () async {
      final detail = '${'a' * 392} ${_key.secret}';
      await expectLater(
        _roundTrip(kind, [
          {
            'error': {'code': 429, 'message': detail}
          }
        ]),
        throwsA(isA<AiError>()
            .having((error) => error.kind, 'kind', AiErrorKind.rate)
            .having((error) => error.message, 'message',
                allOf(contains('[redac'), isNot(contains('test-key'))))),
      );
    });
  }

  test('Responses reports the nested response.failed error', () async {
    await expectLater(
      _roundTrip(ProviderKind.openaiResponses, [
        {
          'type': 'response.failed',
          'response': {
            'error': {
              'type': 'invalid_api_key',
              'message': 'Rejected ${_key.secret}'
            }
          },
        },
      ]),
      throwsA(isA<AiError>()
          .having((error) => error.kind, 'kind', AiErrorKind.auth)
          .having((error) => error.message, 'message', 'Rejected [redacted]')),
    );
  });

  test(
      'media requests share query auth and redact structured errors returned under HTTP 200',
      () async {
    const otherKey = 'retired-fixture-secret';
    final provider = Provider.defaults(
      id: 'fixture',
      name: 'Fixture',
      baseUrl: 'https://relay.example/v1?tenant=base#base-fragment',
      authStyle: AuthStyle.queryKey,
      imagesPath: '/draw?tenant=image',
      speechPath: '/speak#override-fragment',
    );
    final urls = <Uri>[];
    await http.runWithClient(() async {
      final image = await generateImage(
          provider: provider,
          apiKey: _key.secret,
          model: 'demo',
          prompt: 'Tree');
      expect(image.bytes, [1, 2, 3]);
      await expectLater(
        synthesize(
            provider: provider,
            apiKey: _key.secret,
            model: 'demo',
            voice: '',
            text: 'Hello',
            secrets: [otherKey]),
        throwsA(isA<AiError>()
            .having((error) => error.kind, 'kind', AiErrorKind.auth)
            .having((error) => error.message, 'message',
                'Rejected [redacted] and [redacted]')),
      );
    },
        () => MockClient((request) async {
              urls.add(request.url);
              if (request.url.path.endsWith('/draw'))
                return http.Response('{"data":[{"b64_json":"AQID"}]}', 200);
              return http.Response(
                  jsonEncode({
                    'error': {
                      'code': 401,
                      'message': 'Rejected ${_key.secret} and $otherKey'
                    },
                  }),
                  200);
            }));
    expect(urls.map((url) => url.path), ['/v1/draw', '/v1/speak']);
    expect(urls.map((url) => url.queryParameters['tenant']), ['image', 'base']);
    expect(urls.map((url) => url.queryParameters['key']),
        [_key.secret, _key.secret]);
    expect(urls.every((url) => !url.hasFragment), isTrue);
  });

  test('Anthropic still streams text and drains tools', () async {
    final result = await _roundTrip(ProviderKind.anthropic, [
      {
        'type': 'content_block_delta',
        'delta': {'type': 'text_delta', 'text': 'Checking'}
      },
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {'type': 'tool_use', 'id': 'call-1', 'name': 'lookup'}
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': '{"term":"oak"}'}
      },
      {'type': 'content_block_stop', 'index': 1},
    ]);

    expect(result.chunks.map((chunk) => chunk.toString()),
        ['t:Checking', 'tool:lookup']);
    expect(result.chunks.last.call?.args, {'term': 'oak'});
  });

  test('Anthropic collects thinking signatures for the next turn', () async {
    final result = await _roundTrip(ProviderKind.anthropic, [
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'thinking', 'thinking': ''},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'thinking_delta', 'thinking': 'plan'},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'signature_delta', 'signature': 'sig'},
      },
      {'type': 'content_block_stop', 'index': 0},
    ]);

    final reasoning = result.chunks.where((chunk) => chunk.isReasoning).toList();
    expect(reasoning.map((chunk) => chunk.delta), ['plan', '']);
    expect(reasoning.last.signature, 'sig');
  });

  test('Anthropic captures redacted thinking data', () async {
    final result = await _roundTrip(ProviderKind.anthropic, [
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'redacted_thinking', 'data': 'opaque'},
      },
      {'type': 'content_block_stop', 'index': 0},
    ]);
    final reasoning = result.chunks.single;
    expect(reasoning.isReasoning, isTrue);
    expect(reasoning.redacted, 'opaque');
    expect(reasoning.delta, '[Reasoning redacted]');
  });

  test('tool names tolerate full repeats without dropping distinct fragments',
      () {
    final tools = ToolAccumulator();
    tools.feedOpenAi(_chatDelta({
      'tool_calls': [
        {
          'index': 0,
          'function': {'name': 'lookup', 'arguments': '{"term":'}
        },
        {
          'index': 1,
          'function': {'name': 'read_'}
        },
      ],
    }));
    tools.feedOpenAi(_chatDelta({
      'tool_calls': [
        {
          'index': 0,
          'function': {'name': 'lookup', 'arguments': '"oak"}'}
        },
        {
          'index': 1,
          'function': {'name': 'note', 'arguments': '{}'}
        },
      ],
    }));

    final calls = tools.drain();
    expect(calls.map((call) => call.name), ['lookup', 'read_note']);
    expect(calls.first.args, {'term': 'oak'});
  });

  test('Responses joins function call deltas before the done item', () {
    final tools = ToolAccumulator();
    tools.feedResponses({
      'type': 'response.output_item.added',
      'output_index': 2,
      'item': {
        'type': 'function_call',
        'call_id': 'call-delta',
        'name': 'lookup',
      },
    });
    tools.feedResponses({
      'type': 'response.function_call_arguments.delta',
      'output_index': 2,
      'delta': '{"term":',
    });
    tools.feedResponses({
      'type': 'response.function_call_arguments.delta',
      'output_index': 2,
      'delta': '"oak"}',
    });
    tools.feedResponses({
      'type': 'response.output_item.done',
      'output_index': 2,
      'item': {
        'type': 'function_call',
        'call_id': 'call-delta',
        'name': 'lookup',
        'arguments': '',
      },
    });
    final calls = tools.drain();
    expect(calls.single.id, 'call-delta');
    expect(calls.single.args, {'term': 'oak'});
  });
}

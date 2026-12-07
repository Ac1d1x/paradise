import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/adapters.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/tool_wire.dart';

Map<String, dynamic> _chatDelta(Map<String, dynamic> delta) => {
      'choices': [
        {'delta': delta},
      ],
    };

Future<({Map<String, dynamic> requestBody, List<StreamChunk> chunks})> _roundTrip(
  ProviderKind kind,
  List<Map<String, dynamic>> events, {
  List<ChatTurn> messages = const [],
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  late Map<String, dynamic> requestBody;
  server.listen((request) async {
    requestBody = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
    request.response.headers.contentType = ContentType('text', 'event-stream');
    for (final event in events) {
      request.response.write('data: ${jsonEncode(event)}\n\n');
    }
    await request.response.close();
  });

  final provider =
      Provider.defaults(id: 'fixture', name: 'Fixture', kind: kind, baseUrl: 'http://127.0.0.1:${server.port}/v1');
  final chunks = await adapterFor(kind)
      .stream(StreamRequest(
        provider: provider,
        apiKey: 'test-key',
        model: 'demo',
        system: 'System prompt',
        messages: messages,
        temperature: 0,
        maxOutput: 256,
      ))
      .toList();
  return (requestBody: requestBody, chunks: chunks);
}

void main() {
  test('Chat Completions keeps mixed reasoning and text and flushes a literal tag prefix', () async {
    final result = await _roundTrip(ProviderKind.openaiChat, [
      _chatDelta({'reasoning_content': 'plan', 'content': 'answer <'}),
    ]);

    expect(result.requestBody['max_tokens'], 256);
    expect(result.chunks.where((chunk) => chunk.isReasoning).map((chunk) => chunk.delta), ['plan']);
    expect(result.chunks.where((chunk) => chunk.isText).map((chunk) => chunk.delta).join(), 'answer <');
  });

  test('Responses sends its token limit and keeps typed history in tool order', () async {
    final result = await _roundTrip(
      ProviderKind.openaiResponses,
      [
        {'type': 'response.output_text.delta', 'delta': 'Done'},
        {
          'type': 'response.output_item.done',
          'item': {'type': 'function_call', 'call_id': 'next', 'name': 'lookup', 'arguments': '{"term":"cat"}'},
        },
      ],
      messages: const [
        ChatTurn('user', [TextPart('Identify this.'), ImagePart('AAAA', 'image/png')]),
        ChatTurn('assistant', [
          TextPart('Let me check.'),
          ToolCallPart(id: 'lookup-1', name: 'lookup', args: {'term': 'tree'}),
          TextPart('Still checking.'),
        ]),
        ChatTurn('tool', [ToolResultPart(callId: 'lookup-1', name: 'lookup', result: 'oak')]),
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
      {'type': 'function_call', 'call_id': 'lookup-1', 'name': 'lookup', 'arguments': '{"term":"tree"}'},
      {
        'role': 'assistant',
        'content': [
          {'type': 'output_text', 'text': 'Still checking.'},
        ],
      },
      {'type': 'function_call_output', 'call_id': 'lookup-1', 'output': 'oak'},
    ]);
    expect(result.chunks.map((chunk) => chunk.toString()), ['t:Done', 'tool:lookup']);
    expect(result.chunks.last.call?.args, {'term': 'cat'});
  });

  test('Gemini keeps text and reasoning in part order within one event', () async {
    final result = await _roundTrip(ProviderKind.gemini, [
      {
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': 'first'},
                {'thought': true, 'text': 'reconsider'},
                {'text': 'last'},
              ],
            },
          },
        ],
      },
    ]);

    expect(result.chunks.map((chunk) => chunk.toString()), ['t:first', 'r:reconsider', 't:last']);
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

    expect(result.chunks.map((chunk) => chunk.toString()), ['t:Checking', 'tool:lookup']);
    expect(result.chunks.last.call?.args, {'term': 'oak'});
  });

  test('tool names tolerate full repeats without dropping distinct fragments', () {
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
}

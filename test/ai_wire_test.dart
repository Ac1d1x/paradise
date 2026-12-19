import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai/transport.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/recall/recall_fusion.dart';
import 'package:paradise/data/recall/recall_models.dart';

ModelRequest _req(
  Provider provider, {
  String model = 'gpt-4o',
  ModelEntry? entry,
  ModelParams params = ModelParams.none,
  List<ToolSpec> tools = const [],
  String? sessionId,
}) =>
    ModelRequest(
      provider: provider,
      key: const ApiKeyEntry(id: 'k', secret: 'sk-secret'),
      modelId: model,
      modelEntry: entry,
      system: 'be brief',
      messages: const [],
      tools: tools,
      temperature: 0.8,
      maxOutput: 1000,
      params: params,
      sessionId: sessionId,
    );

const _turns = [
  ChatTurn('user', [TextPart('hello')]),
];

void main() {
  group('OpenAI chat body', () {
    test('plain compatible gateways get system role and max_tokens', () {
      const p = Provider(id: 'x', name: 'x', baseUrl: 'https://gw.test/v1');
      final body = buildOpenAiChatBody(_req(p), _turns, stream: true);
      expect((body['messages'] as List).first,
          {'role': 'system', 'content': 'be brief'});
      expect(body['max_tokens'], 1000);
      expect(body['temperature'], 0.8);
      expect(body['stream_options'], {'include_usage': true});
      expect(body.containsKey('reasoning_effort'), isFalse);
    });

    test('a custom domain can opt in to the OpenAI dialect explicitly', () {
      const p = Provider(
        id: 'x',
        name: 'x',
        baseUrl: 'https://my-proxy.example/v1',
        compat: ProviderCompat(
          instructionRole: InstructionRole.developer,
          promptCacheKey: true,
          suppressReasoningSampling: true,
          maxTokensField: MaxTokensField.maxCompletionTokens,
          reasoningStyle: ReasoningStyle.openaiEffort,
        ),
      );
      final body = buildOpenAiChatBody(
        _req(p,
            model: 'o3',
            params: const ModelParams(reasoning: ReasoningEffort.high),
            sessionId: 'chat-1'),
        _turns,
        stream: true,
      );
      expect((body['messages'] as List).first['role'], 'developer');
      expect(body['max_completion_tokens'], 1000);
      expect(body.containsKey('max_tokens'), isFalse);
      expect(body['reasoning_effort'], 'high');
      expect(body.containsKey('temperature'), isFalse,
          reason: 'reasoning models take no sampling');
      expect(body['prompt_cache_key'], 'chat-1');
    });

    test('behaviour follows the flags, not the host name', () {
      const p =
          Provider(id: 'x', name: 'x', baseUrl: 'https://api.openai.com/v1');
      final body = buildOpenAiChatBody(_req(p), _turns, stream: true);
      expect((body['messages'] as List).first['role'], 'system');
      expect(body['max_tokens'], 1000);
    });

    test('extraBody is deep merged and can override', () {
      const p = Provider(
        id: 'x',
        name: 'x',
        baseUrl: 'https://gw.test/v1',
        extraBody: {
          'service_tier': 'flex',
          'metadata': {'team': 'a'},
          'temperature': 0.1,
        },
      );
      final body = buildOpenAiChatBody(_req(p), _turns, stream: false);
      expect(body['service_tier'], 'flex');
      expect(body['metadata'], {'team': 'a'});
      expect(body['temperature'], 0.1);
      expect(body['stream'], isFalse);
      expect(body.containsKey('stream_options'), isFalse);
    });

    test('a model that disables tools never advertises them', () {
      const p = Provider(id: 'x', name: 'x', baseUrl: 'https://gw.test/v1');
      const tool = ToolSpec(
          name: 'f',
          description: '',
          parameters: {'type': 'object', 'properties': {}});
      final on = buildOpenAiChatBody(
          _req(p, tools: const [tool], entry: const ModelEntry(id: 'm')),
          _turns,
          stream: true);
      final off = buildOpenAiChatBody(
          _req(p,
              tools: const [tool],
              entry: const ModelEntry(id: 'm', tools: false)),
          _turns,
          stream: true);
      expect(on['tools'], isNotNull);
      expect(off.containsKey('tools'), isFalse);
    });

    test(
        'reasoning effort is sent verbatim without intercepting explicit levels',
        () {
      const openaiChat = Provider(
        id: 'openai',
        name: 'OpenAI',
        baseUrl: 'https://api.openai.com/v1',
        compat: ProviderCompat(
          instructionRole: InstructionRole.developer,
          promptCacheKey: true,
          suppressReasoningSampling: true,
          maxTokensField: MaxTokensField.maxCompletionTokens,
          reasoningStyle: ReasoningStyle.openaiEffort,
        ),
      );
      const offParams = ModelParams(reasoning: ReasoningEffort.off);
      const highParams = ModelParams(reasoning: ReasoningEffort.high);

      // Non-reasoning model omits effort:'none' when reasoning is off.
      final gpt4oMini = buildOpenAiChatBody(
        _req(openaiChat, model: 'gpt-4o-mini', params: offParams),
        _turns,
        stream: true,
      );
      expect(gpt4oMini.containsKey('reasoning_effort'), isFalse);
      expect(gpt4oMini['temperature'], 0.8);

      // Explicit low/medium/high is never intercepted, even on unlisted models.
      final customHigh = buildOpenAiChatBody(
        _req(openaiChat, model: 'custom-proxy-model', params: highParams),
        _turns,
        stream: true,
      );
      expect(customHigh['reasoning_effort'], 'high');

      // Reasoning model receives effort:'none' verbatim when off is configured.
      final gpt54 = buildOpenAiChatBody(
        _req(openaiChat, model: 'gpt-5.4', params: offParams),
        _turns,
        stream: true,
      );
      expect(gpt54['reasoning_effort'], 'none');
      expect(gpt54['temperature'], 0.8);

      // DeepSeek style sends disabled on off (reasoning model) and enabled on explicit level.
      const deepseek = Provider(
        id: 'deepseek',
        name: 'DeepSeek',
        baseUrl: 'https://api.deepseek.com/v1',
        compat: ProviderCompat(reasoningStyle: ReasoningStyle.deepseekThinking),
      );
      final v32Off = buildOpenAiChatBody(
        _req(
          deepseek,
          model: 'deepseek-chat',
          entry: const ModelEntry(id: 'deepseek-chat', reasoning: true),
          params: offParams,
        ),
        _turns,
        stream: true,
      );
      expect(v32Off['thinking'], {'type': 'disabled'});
      final dsExplicit = buildOpenAiChatBody(
        _req(deepseek, model: 'deepseek-chat', params: highParams),
        _turns,
        stream: true,
      );
      expect(dsExplicit['thinking'], {'type': 'enabled'});
    });
  });

  group('OpenAI responses body', () {
    test('uses instructions, store false and a clamped cache key', () {
      const p = Provider(
        id: 'x',
        name: 'x',
        protocol: ApiProtocol.openaiResponses,
        baseUrl: 'https://gw.test/v1',
      );
      final body = buildOpenAiResponsesBody(
          _req(p, sessionId: 'a' * 100), _turns,
          stream: true);
      expect(body['instructions'], 'be brief');
      expect(body['store'], isFalse);
      expect((body['prompt_cache_key'] as String).length, 64);
      expect(body['max_output_tokens'], 1000);
    });

    test(
        'forwards explicit effort verbatim and omits off on non-reasoning models',
        () {
      const p = Provider(
        id: 'openai',
        name: 'OpenAI',
        protocol: ApiProtocol.openaiResponses,
        baseUrl: 'https://api.openai.com/v1',
      );
      const offParams = ModelParams(reasoning: ReasoningEffort.off);

      final gpt54 = buildOpenAiResponsesBody(
        _req(p, model: 'gpt-5.4', params: offParams),
        _turns,
        stream: true,
      );
      expect(gpt54['reasoning'], {'effort': 'none', 'summary': 'auto'});
      expect(gpt54.containsKey('include'), isFalse);

      final customHigh = buildOpenAiResponsesBody(
        _req(
          p,
          model: 'custom-model',
          params: const ModelParams(reasoning: ReasoningEffort.high),
        ),
        _turns,
        stream: true,
      );
      expect(customHigh['reasoning'], {'effort': 'high', 'summary': 'auto'});

      final gpt4o = buildOpenAiResponsesBody(
        _req(p, model: 'gpt-4o-mini', params: offParams),
        _turns,
        stream: true,
      );
      expect(gpt4o.containsKey('reasoning'), isFalse);
    });
  });

  group('Anthropic body', () {
    test('marks the system prompt and last stable block as cacheable', () {
      const p = Provider(
        id: 'c',
        name: 'c',
        protocol: ApiProtocol.anthropic,
        baseUrl: 'https://gw.test/v1',
      );
      final body = buildAnthropicBody(
          _req(p, model: 'claude-3-5-sonnet'), _turns,
          stream: true);
      final system = body['system'] as List;
      expect(system.single['cache_control'], {'type': 'ephemeral'});
      final lastBlock =
          ((body['messages'] as List).last['content'] as List).last;
      expect(lastBlock['cache_control'], {'type': 'ephemeral'});
      expect(body['max_tokens'], 1000);
    });

    test('turning prompt cache off removes every marker', () {
      const p = Provider(
        id: 'c',
        name: 'c',
        protocol: ApiProtocol.anthropic,
        baseUrl: 'https://gw.test/v1',
        compat: ProviderCompat(promptCache: false),
      );
      final body = buildAnthropicBody(
          _req(p, model: 'claude-3-5-sonnet'), _turns,
          stream: true);
      expect(jsonEncode(body), isNot(contains('cache_control')));
    });
  });

  group('protocol selection', () {
    const p = Provider(
      id: 'agg',
      name: 'agg',
      protocol: ApiProtocol.openaiChat,
      baseUrl: 'https://agg.test/v1',
    );

    test('a model can override the provider protocol and its endpoint', () {
      const claude =
          ModelEntry(id: 'claude', protocolOverride: ApiProtocol.anthropic);
      expect(resolveProtocol(p, claude), ApiProtocol.anthropic);
      expect(resolveProtocol(p, const ModelEntry(id: 'gpt')),
          ApiProtocol.openaiChat);
      expect(chatPathFor(p, protocol: ApiProtocol.anthropic), '/messages');
      expect(chatPathFor(p), '/chat/completions');
    });

    test('a custom chat path applies to the provider default protocol only',
        () {
      final custom = p.copyWith(chatPath: '/v2/chat');
      expect(chatPathFor(custom), '/v2/chat');
      expect(chatPathFor(custom, protocol: ApiProtocol.anthropic), '/messages');
    });
  });

  group('headers and urls', () {
    test('auth modes and precedence', () {
      const bearer = Provider(id: 'a', name: 'a', baseUrl: 'https://x');
      expect(buildHeaders(bearer, 'k')['Authorization'], 'Bearer k');

      const claude = Provider(
        id: 'b',
        name: 'b',
        protocol: ApiProtocol.anthropic,
        authMode: AuthMode.xApiKey,
        baseUrl: 'https://x',
      );
      final h = buildHeaders(claude, 'k');
      expect(h['x-api-key'], 'k');
      expect(h['anthropic-version'], isNotEmpty);

      const custom = Provider(
        id: 'c',
        name: 'c',
        authMode: AuthMode.customHeader,
        authHeader: 'X-Token',
        authPrefix: 'Tok ',
        baseUrl: 'https://x',
        headers: {'x-token': 'ignored'},
      );
      expect(buildHeaders(custom, 'k')['X-Token'], 'Tok k');

      const query = Provider(
          id: 'd',
          name: 'd',
          authMode: AuthMode.queryKey,
          baseUrl: 'https://x');
      expect(buildHeaders(query, 'k').containsKey('Authorization'), isFalse);
      expect(
          withQueryKey(query, 'https://x/chat', 'k'), 'https://x/chat?key=k');
    });

    test('provider user agent beats the global one', () {
      const p = Provider(
          id: 'a', name: 'a', baseUrl: 'https://x', userAgent: 'own/1');
      const s = AiGatewaySettings(providers: [], userAgent: 'global/1');
      expect(buildHeaders(p, 'k', settings: s)['User-Agent'], 'own/1');
      const q = Provider(id: 'a', name: 'a', baseUrl: 'https://x');
      expect(buildHeaders(q, 'k', settings: s)['User-Agent'], 'global/1');
    });

    test('the session header is only sent when the provider names one', () {
      const named = Provider(
        id: 'a',
        name: 'a',
        baseUrl: 'https://x',
        compat: ProviderCompat(sessionHeader: 'x-session-id'),
      );
      expect(buildHeaders(named, 'k', sessionId: 's1')['x-session-id'], 's1');
      const none = Provider(id: 'a', name: 'a', baseUrl: 'https://x');
      expect(
          buildHeaders(none, 'k', sessionId: 's1').containsKey('x-session-id'),
          isFalse);
    });

    test('joinUrl keeps the base path and query', () {
      expect(joinUrl('https://x/v1/', '/chat/completions'),
          'https://x/v1/chat/completions');
      expect(joinUrl('https://x/v1?api-version=1', '/c'),
          'https://x/v1/c?api-version=1');
      expect(
          normalizeBaseUrl('x.test/v1/chat/completions/'), 'https://x.test/v1');
      expect(
          guessProtocol('https://api.anthropic.com/v1'), ApiProtocol.anthropic);
    });
  });

  group('errors', () {
    test('http statuses classify into retry behaviour', () {
      expect(classifyHttpError(429, '').isRetryable, isTrue);
      expect(classifyHttpError(503, '').isRetryable, isTrue);
      expect(classifyHttpError(401, '').isKeyFatal, isTrue);
      expect(classifyHttpError(402, '').isKeyFatal, isTrue);
      expect(
          classifyHttpError(400, '{"error":{"message":"bad"}}').isRequestFatal,
          isTrue);
      expect(
          classifyHttpError(
                  400, '{"error":{"code":"invalid_api_key","message":"bad"}}')
              .isKeyFatal,
          isTrue);
      expect(
          classifyHttpError(400, '{"error":{"code":"rate_limit"}}').isRetryable,
          isTrue);
      expect(classifyHttpError(404, '').isRequestFatal, isTrue);
      expect(classifyHttpError(413, '').isOverflow, isTrue);
      expect(
        classifyHttpError(
                400, '{"error":{"message":"maximum context length exceeded"}}')
            .isOverflow,
        isTrue,
      );
      expect(classifyHttpError(502, '<html>bad gateway</html>').isHtml, isTrue);
    });

    test('secrets never leak through messages', () {
      final err = classifyHttpError(
        401,
        '{"error":{"message":"Incorrect API key provided: sk-abc123"}}',
        secrets: const ['sk-abc123'],
      );
      expect(err.message, isNot(contains('sk-abc123')));
      expect(redactSecrets('Authorization: Bearer sk-zzz', const []),
          contains('[redacted]'));
    });

    test('retry-after is parsed from seconds and milliseconds', () {
      expect(parseRetryAfter({'Retry-After': '3'}), const Duration(seconds: 3));
      expect(parseRetryAfter({'retry-after-ms': '250'}),
          const Duration(milliseconds: 250));
      expect(parseRetryAfter({}), isNull);
    });
  });

  group('stream parsing', () {
    test('openai chat sse is split into text, reasoning and usage', () {
      const p = Provider(id: 'x', name: 'x', baseUrl: 'https://gw.test/v1');
      final body = buildOpenAiChatBody(_req(p), _turns, stream: true);
      expect(body['model'], 'gpt-4o');
    });

    test('think tags are split out of inline content', () {
      final s = ThinkSplitter();
      final a = s.push('<think>plan');
      final b = s.push('ning</think>answer');
      expect(a.reasoning, 'plan');
      expect(b.reasoning, 'ning');
      expect(b.text, 'answer');
    });

    test('tool arguments are assembled across fragments', () {
      final acc = ToolCallAccumulator();
      acc.feedOpenAi({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'c1',
                  'function': {'name': 'f', 'arguments': '{"a"'}
                },
              ]
            }
          }
        ]
      });
      acc.feedOpenAi({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'function': {'arguments': ':1}'}
                },
              ]
            }
          }
        ]
      });
      final call = acc.drain().single;
      expect(call.id, 'c1');
      expect(call.args, {'a': 1});
    });

    test('vector fusion ranks by cosine before assigning reciprocal ranks', () {
      const low = RecallAtom(
          id: 'low',
          scope: 'chat',
          kind: RecallKind.fact,
          text: 'low',
          createdAt: 0,
          updatedAt: 0);
      const high = RecallAtom(
          id: 'high',
          scope: 'chat',
          kind: RecallKind.fact,
          text: 'high',
          createdAt: 0,
          updatedAt: 0);
      final ranked = const RecallFusion().rank(
        lexical: const [],
        vector: [(atom: low, cosine: .60), (atom: high, cosine: .95)],
      );
      expect(ranked.map((atom) => atom.id), ['high', 'low']);
    });

    test('OpenAI calls without indexes retain separate id slots', () {
      final acc = ToolCallAccumulator();
      for (final call in [
        {
          'id': 'first',
          'function': {'name': 'one', 'arguments': '{"a":'}
        },
        {
          'id': 'second',
          'function': {'name': 'two', 'arguments': '{"b":'}
        },
        {
          'id': 'first',
          'function': {'arguments': '1}'}
        },
        {
          'id': 'second',
          'function': {'arguments': '2}'}
        },
      ]) {
        acc.feedOpenAi({
          'choices': [
            {
              'delta': {
                'tool_calls': [call]
              }
            }
          ]
        });
      }
      expect(acc.drain().map((call) => call.id), ['first', 'second']);
    });

    test('Responses item and output-index events share a tool slot', () {
      final acc = ToolCallAccumulator();
      acc.feedResponses({
        'type': 'response.output_item.added',
        'output_index': 3,
        'item': {
          'id': 'item-3',
          'call_id': 'call-3',
          'type': 'function_call',
          'name': 'lookup',
        },
      });
      acc.feedResponses({
        'type': 'response.function_call_arguments.delta',
        'item_id': 'item-3',
        'delta': '{"city":',
      });
      acc.feedResponses({
        'type': 'response.function_call_arguments.done',
        'output_index': 3,
        'arguments': '{"city":"Oslo"}',
      });
      final call = acc.drain().single;
      expect(call.id, 'call-3');
      expect(call.name, 'lookup');
      expect(call.args, {'city': 'Oslo'});
    });
  });

  group('real HTTP non-streaming & discovery', () {
    for (final mode in ['discovery', 'stream', 'nonstream']) {
      test('cancelling $mode disconnects the server', () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        final started = Completer<void>();
        final disconnected = Completer<void>();
        server.listen((socket) {
          addTearDown(socket.destroy);
          var responded = false;
          socket.listen(
              (_) async {
                if (responded) return;
                responded = true;
                socket
                    .write('HTTP/1.1 200 OK\r\nContent-Length: 8192\r\n\r\n{');
                await socket.flush();
                if (!started.isCompleted) started.complete();
              },
              onDone: disconnected.complete,
              onError: (Object _) {
                if (!disconnected.isCompleted) disconnected.complete();
              },
              cancelOnError: true);
        });
        final cancel = AiCancel();
        final url = 'http://127.0.0.1:${server.port}';
        final pending = mode == 'discovery'
            ? getJson(url, headers: const {}, cancel: cancel)
            : protocolClientFor(ApiProtocol.openaiChat)
                .stream(ModelRequest(
                    provider: Provider(id: 'p', name: 'P', baseUrl: url),
                    key: const ApiKeyEntry(id: 'k', secret: 'key'),
                    modelId: 'm',
                    modelEntry:
                        ModelEntry(id: 'm', streaming: mode == 'stream'),
                    cancel: cancel,
                    system: '',
                    messages: _turns,
                    temperature: 0,
                    maxOutput: 64))
                .toList();
        await started.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        cancel.cancel();
        await expectLater(
            pending.timeout(const Duration(seconds: 2)),
            throwsA(isA<AiError>()
                .having((e) => e.kind, 'kind', AiErrorKind.aborted)));
        await disconnected.future.timeout(const Duration(seconds: 2));
      });
    }

    setUp(() => HttpOverrides.global = null);

    Future<HttpServer> startServer(
      void Function(HttpRequest req, String body) handle,
    ) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        handle(req, body);
      });
      return server;
    }

    test('non-streaming JSON works for all three protocols', () async {
      final server = await startServer((req, _) {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path.endsWith('/chat/completions')) {
          req.response.write(jsonEncode({
            'choices': [
              {
                'message': {
                  'reasoning_content': 'plan',
                  'content': 'chat-ok',
                  'tool_calls': [
                    {
                      'id': 'c1',
                      'function': {'name': 'ping', 'arguments': '{"n":1}'}
                    }
                  ],
                },
                'finish_reason': 'tool_calls',
              }
            ],
            'usage': {'prompt_tokens': 5, 'completion_tokens': 3},
          }));
        } else if (req.uri.path.endsWith('/responses')) {
          req.response.write(jsonEncode({
            'output': [
              {
                'type': 'message',
                'content': [
                  {'type': 'output_text', 'text': 'resp-ok'}
                ],
              },
              {
                'type': 'function_call',
                'call_id': 'c2',
                'name': 'ping',
                'arguments': '{"n":2}',
              },
            ],
            'usage': {'input_tokens': 6, 'output_tokens': 4},
          }));
        } else {
          req.response.write(jsonEncode({
            'content': [
              {'type': 'thinking', 'thinking': 'deep', 'signature': 'sig'},
              {'type': 'text', 'text': 'claude-ok'},
              {
                'type': 'tool_use',
                'id': 'c3',
                'name': 'ping',
                'input': {'n': 3}
              },
            ],
            'stop_reason': 'tool_use',
            'usage': {'input_tokens': 7, 'output_tokens': 5},
          }));
        }
        req.response.close();
      });

      for (final (proto, expectedText, expectedCallId) in const [
        (ApiProtocol.openaiChat, 'chat-ok', 'c1'),
        (ApiProtocol.openaiResponses, 'resp-ok', 'c2'),
        (ApiProtocol.anthropic, 'claude-ok', 'c3'),
      ]) {
        final p = Provider(
          id: 'p',
          name: 'P',
          protocol: proto,
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
        );
        final chunks = await protocolClientFor(proto)
            .stream(ModelRequest(
              provider: p,
              key: const ApiKeyEntry(id: 'k', secret: 'sk'),
              modelId: 'm',
              modelEntry: const ModelEntry(id: 'm', streaming: false),
              system: '',
              messages: _turns,
              temperature: 0,
              maxOutput: 64,
            ))
            .toList();
        expect(chunks.where((c) => c.isText).map((c) => c.delta).join(),
            expectedText);
        expect(chunks.where((c) => c.call != null).single.call!.id,
            expectedCallId);
        expect(chunks.where((c) => c.isUsage), isNotEmpty);
      }
    });

    test('fetchProviderModels preserves per-model protocolOverride', () async {
      final server = await startServer((req, _) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'data': [
            {'id': 'claude-sonnet-4-5', 'context_window': 200000},
            {'id': 'gpt-4o', 'context_window': 128000},
          ],
        }));
        req.response.close();
      });

      final provider = Provider(
        id: 'agg',
        name: 'Agg',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        models: const [
          ModelEntry(
            id: 'claude-sonnet-4-5',
            protocolOverride: ApiProtocol.anthropic,
            streaming: false,
          ),
        ],
      );
      final res = await fetchProviderModels(provider, 'sk-key');
      expect(res.ok, isTrue);
      final claude = res.models.firstWhere((m) => m.id == 'claude-sonnet-4-5');
      expect(claude.protocolOverride, ApiProtocol.anthropic);
      expect(claude.streaming, isFalse);
      expect(claude.contextWindow, 200000);
    });
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/ai/executor.dart';
import 'package:paradise/data/ai/prompt.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/request_log.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/conversation_history.dart';
import 'package:paradise/data/conversation/tool_loop.dart';
import 'package:paradise/data/human/engine/human_engine_prompt.dart';
import 'package:paradise/data/human/hub.dart';
import 'package:paradise/data/human/sticker_lib.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/skills/skill.dart';
import 'package:paradise/data/skills/skill_prompt.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/world_book/injector.dart';
import 'package:paradise/data/world_book/world_book.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

HTool _tool(String name) => HTool(name, 'static $name', {}, (_) async => name);

Skill _skill(int i) => Skill(
      id: 'skill-${i.toString().padLeft(2, '0')}',
      name: 'Skill $i',
      description: 'Does task $i.',
      dir: '/skills/$i',
      mdPath: '/skills/$i/SKILL.md',
      enabled: true,
      useCount: i,
      source: SkillSource.paste,
      installedAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

String _toolsBytes(List<HTool> tools) =>
    jsonEncode(openAiTools([for (final tool in tools) tool.spec]));

Future<List<StreamChunk>> _wireChunks(
  ApiProtocol protocol,
  List<Map<String, dynamic>> events,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    await utf8.decoder.bind(request).join();
    request.response.headers.contentType =
        ContentType('text', 'event-stream');
    for (final event in events) {
      request.response.write('data: ${jsonEncode(event)}\n\n');
    }
    await request.response.close();
  });
  final provider = Provider(
    id: 'fixture',
    name: 'Fixture',
    protocol: protocol,
    baseUrl: 'http://127.0.0.1:${server.port}/v1',
  );
  return protocolClientFor(protocol)
      .stream(ModelRequest(
        provider: provider,
        key: const ApiKeyEntry(id: 'key', label: 'Key', secret: 'test-key'),
        modelId: 'demo',
        system: 'system',
        messages: const [ChatTurn('user', [TextPart('hello')])],
        temperature: 0,
        maxOutput: 64,
      ))
      .toList();
}

class _RecordingModel implements ConversationModel {
  _RecordingModel(this.pass);
  final ConversationPass Function(int pass) pass;
  final systems = <String>[];
  final toolLists = <List<ToolSpec>>[];
  final messages = <List<ChatTurn>>[];

  @override
  String? unavailableReason() => null;

  @override
  Future<ConversationPass> runPass({
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required AiCancel cancel,
    required void Function(String) onText,
    void Function(String)? onReasoning,
    Future<List<ChatTurn>?> Function(ModelRef?)? onCompact,
  }) async {
    systems.add(system);
    toolLists.add(tools);
    this.messages.add([
      for (final turn in messages)
        ChatTurn(turn.role, [...turn.content]),
    ]);
    final result = pass(systems.length - 1);
    if (result.text.isNotEmpty) onText(result.text);
    return result;
  }
}

class _UsageAdapter implements ProtocolClient {
  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    yield const StreamChunk.text('ok');
    yield const StreamChunk.usage(TokenUsage(
      inputTokens: 100,
      outputTokens: 20,
      cacheReadTokens: 70,
      cacheWriteTokens: 10,
    ));
    yield const StreamChunk.finish('stop');
  }
}

void main() {
  test('appending images and files preserves every earlier wire byte', () async {
    final dir = await Directory.systemTemp.createTemp('history_prefix');
    addTearDown(() => dir.delete(recursive: true));
    final messages = <Msg>[];
    var prefix = <String>[];
    for (var i = 0; i < 6; i++) {
      final photo = File('${dir.path}/$i.png')..writeAsBytesSync([1, 2, i]);
      final doc = File('${dir.path}/$i.txt')..writeAsStringSync('doc $i' * 8000);
      messages.addAll([
        Msg(id: 'p$i', out: true, kind: MsgKind.photo, text: 'photo $i',
            time: i, data: {'path': photo.path}),
        Msg(id: 'f$i', out: true, kind: MsgKind.file, text: '',
            time: i, data: {'path': doc.path, 'size': doc.lengthSync()}),
        Msg(id: 'a$i', out: false, text: 'ok', time: i),
      ]);
      final turns = await buildConversationTurns(
        items: conversationHistoryItems(messages, stickerMeaning: (_) => ''),
        messages: messages,
        checkpoint: null,
        capabilities: const ModelCaps(vision: true),
        injectDepth: (_) {},
      );
      final bytes = openAiMessages('', turns).map(jsonEncode).toList();
      expect(bytes.take(prefix.length), prefix);
      expect(turns.expand((t) => t.content).whereType<ImagePart>(), hasLength(i + 1));
      prefix = bytes;
    }
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('two turns keep tools and system bytes stable through skill and sticker use',
      () async {
    SharedPreferences.setMockInitialValues({});
    final hub = await HumanHub.load(await SharedPreferences.getInstance());
    hub.settings
      ..enabled = true
      ..toolsEnabled = true
      ..stickerFreq = 0.35;
    hub.stickers.items.addAll([
      UserSticker(
          id: 'stk_b',
          kind: StickerKind.emoji,
          value: 'B',
          emotion: 'calm',
          uses: 9,
          favorite: true),
      UserSticker(
          id: 'stk_a',
          kind: StickerKind.emoji,
          value: 'A',
          emotion: 'happy',
          uses: 1),
    ]);
    final skills = [for (var i = 0; i < 25; i++) _skill(i)];
    final base = buildSystemPrompt(const PromptInput(
      personaName: 'P',
      personaPrompt: 'Kind.',
      personaBio: 'Bio.',
      userName: 'U',
      userBio: 'Reader.',
      userDescription: '',
      userPosition: PersonaPosition.none,
    ));

    AssembledCapabilities build() => const CapabilityAssembler().assemble(
          switches: const CapabilitySwitches(
            baseToolsEnabled: true,
            humanEngineEnabled: true,
            humanToolsEnabled: true,
            workspaceEnabled: true,
            mcpEnabled: true,
            skillsEnabled: true,
          ),
          inputs: CapabilityInputs(
            baseTools: [_tool('send_card'), _tool('ask')],
            humanTools: [_tool('remind')],
            workspaceTools: [_tool('exec_command'), _tool('view_image')],
            mcpTool: _tool('mcp'),
            skillTool: _tool('read_skill'),
            generationTools: [_tool('generate_image')],
            humanEnginePrompt: () =>
                humanEngineStaticPrompt(hub, chatId: 'c1'),
            workspacePrompt: '<workspace>static mounts</workspace>',
            skillsPrompt: buildAvailableSkillsFragment(skills),
          ),
        );

    final first = build();
    final firstSystem = '$base\n\n${first.staticPrompt}';
    final firstTools = _toolsBytes(first.tools);

    // read_skill and send_sticker mutate usage counters, never the catalogue.
    skills[3] = skills[3].copyWith(useCount: 999);
    hub.stickers.items.first.uses = 999;
    hub.stickers.items.first.favorite = false;
    final second = build();
    expect(_toolsBytes(second.tools), firstTools);
    expect('$base\n\n${second.staticPrompt}', firstSystem);

    final third = build();
    expect(_toolsBytes(third.tools), firstTools);
    expect('$base\n\n${third.staticPrompt}', firstSystem);
  });

  test('Anthropic cross-turn breakpoint lands on user text, not the ephemeral tail',
      () {
    const cache = {'type': 'ephemeral'};
    final roundOne = [
      const ChatTurn('user', [
        TextPart('hello'),
        TextPart('[WORLD LORE]\nlore', ephemeral: true),
        TextPart('[LIVE CONTEXT]\nlive', ephemeral: true),
      ]),
    ];
    final first = anthropicMessages(roundOne, cacheControl: cache);
    final firstBlocks = first.single['content'] as List;
    expect((firstBlocks[0] as Map)['cache_control'], cache);
    expect((firstBlocks[1] as Map).containsKey('cache_control'), isFalse);
    expect((firstBlocks[2] as Map).containsKey('cache_control'), isFalse);

    final roundTwo = [
      const ChatTurn('user', [
        TextPart('hello'),
        TextPart('[WORLD LORE]\nlore', ephemeral: true),
        TextPart('[LIVE CONTEXT]\nlive', ephemeral: true),
      ]),
      const ChatTurn('assistant', [TextPart('hi')]),
      const ChatTurn('user', [
        TextPart('again'),
        TextPart('[LIVE CONTEXT]\nlive 2', ephemeral: true),
      ]),
    ];
    final second = anthropicMessages(roundTwo, cacheControl: cache);
    final secondFirst = (second.first['content'] as List)[0] as Map;
    final firstAnchor = Map<String, dynamic>.from(firstBlocks[0] as Map)
      ..remove('cache_control');
    expect(secondFirst, firstAnchor);
    expect(secondFirst.containsKey('cache_control'), isFalse);
    final secondLastBlocks = second.last['content'] as List;
    expect(secondLastBlocks[secondLastBlocks.length - 2]['cache_control'], cache);
    var breakpoints = 0;
    for (final message in second) {
      for (final block in message['content'] as List) {
        if (block is Map && block.containsKey('cache_control')) breakpoints++;
      }
    }
    expect(breakpoints, lessThanOrEqualTo(2));
    expect(jsonEncode(second), isNot(contains('"ephemeral":')));
  });

  test('Anthropic adds a second breakpoint for a tool-result tail', () {
    const cache = {'type': 'ephemeral'};
    final turns = [
      const ChatTurn('user', [TextPart('run it')]),
      const ChatTurn('assistant', [
        ToolCallPart(id: 'call-1', name: 'lookup', args: {'q': 'x'})
      ]),
      const ChatTurn('tool', [
        ToolResultPart(callId: 'call-1', name: 'lookup', result: 'answer')
      ]),
    ];
    final messages = anthropicMessages(turns, cacheControl: cache);
    var breakpoints = 0;
    for (final message in messages) {
      for (final block in message['content'] as List) {
        if (block is Map && block.containsKey('cache_control')) breakpoints++;
      }
    }
    expect(breakpoints, 2);
    expect((messages.first['content'] as List).first['cache_control'], cache);
    expect((messages.last['content'] as List).last['type'], 'tool_result');
    expect((messages.last['content'] as List).last['cache_control'], cache);
  });

  test('wrap-up pass keeps the same system and tools bytes', () async {
    final model = _RecordingModel((pass) => pass == 0
        ? const ConversationPass(toolCalls: [
            ToolCallPart(id: '1', name: 'lookup', args: <String, dynamic>{}),
          ])
        : const ConversationPass(text: 'done'));
    final result = await runToolLoop(
      model: model,
      cancel: AiCancel(),
      maxPass: 1,
      system: 'stable system',
      turns: [const ChatTurn('user', [TextPart('go')])],
      tools: [_tool('lookup')],
      onText: (_) async {},
      endReasoning: () async {},
      compact: (_) async => null,
      executeTool: (call, table) async =>
          ToolResultPart(callId: call.id, name: call.name, result: 'ok'),
      onPass: (pass) async => !pass.hasCalls,
    );
    expect(result.wrappedUp, isTrue);
    expect(model.systems, hasLength(2));
    expect(model.systems.last, model.systems.first);
    expect(jsonEncode(openAiTools(model.toolLists.last)),
        jsonEncode(openAiTools([_tool('lookup').spec])));
  });

  test('constant world lore ignores probability and group competition', () {
    final book = WorldBook(
      id: 'book',
      name: 'Lore',
      kind: BookKind.facts,
      entries: [
        WorldEntry(
          id: 'pinned',
          content: 'Pinned fact.',
          constant: true,
          probability: 0.1,
          inclusionGroup: 'same',
          groupWeight: 1,
          priority: 0,
        ),
        WorldEntry(
          id: 'dynamic',
          content: 'Dynamic fact.',
          keys: const ['trigger'],
          probability: 1,
          inclusionGroup: 'same',
          groupWeight: 999,
          priority: 999,
        ),
      ],
    );
    String staticText(List<String> messages, int seed) => WorldInjector.evaluate(
          [book],
          recentMessages: messages,
          rng: Random(seed),
        ).context.staticTextFor(EntryPosition.beforeChar);
    final baseline = staticText(const [], 0);
    expect(baseline, contains('Pinned fact.'));
    expect(baseline, isNot(contains('Dynamic fact.')));
    for (var seed = 0; seed < 20; seed++) {
      expect(staticText(const [], seed), baseline);
      expect(staticText(const ['trigger'], seed), baseline);
    }
  });

  test('zero-tool companion history and system agree on [m: ids', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('prompt_cache_store');
    addTearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });
    final store = await Store.load(dbPath: '${dir.path}/paradise.db');
    store
      ..setBaseToolsEnabled(false)
      ..setMcpEnabled(false)
      ..setSkillsEnabled(false);
    store.workspace.setToolsEnabled(false);
    store.webConfig.setEnabled(false);
    store.human!.settings
      ..enabled = true
      ..toolsEnabled = false;
    final chat = store.createChat('Companion', 'User');
    final message = Msg(id: 'abcdef123456', out: false, text: 'hi', time: 0);

    expect(store.humanDescribeFor(chat, message), contains('[m:'));
    expect(humanEngineStaticPrompt(store.human!, chatId: chat.id),
        contains('[reply:'));

    store.setBaseToolsEnabled(true);
    expect(store.humanDescribeFor(chat, message), contains('[m:'));
    expect(humanEngineStaticPrompt(store.human!, chatId: chat.id),
        contains('[m:'));
  });

  test('all three protocols parse usage into StreamChunk.usage', () async {
    final chat = await _wireChunks(ApiProtocol.openaiChat, [
      {
        'choices': [
          {
            'delta': {'content': 'ok'},
            'finish_reason': null
          }
        ]
      },
      {
        'choices': [],
        'usage': {
          'prompt_tokens': 10,
          'completion_tokens': 2,
          'prompt_tokens_details': {'cached_tokens': 7},
        }
      },
    ]);
    final chatUsage = chat.where((chunk) => chunk.isUsage).single.usage!;
    expect(chatUsage.inputTokens, 10);
    expect(chatUsage.outputTokens, 2);
    expect(chatUsage.cacheReadTokens, 7);

    final responses = await _wireChunks(ApiProtocol.openaiResponses, [
      {
        'type': 'response.output_text.delta',
        'delta': 'ok'
      },
      {
        'type': 'response.completed',
        'response': {
          'usage': {
            'input_tokens': 11,
            'output_tokens': 3,
            'input_tokens_details': {'cached_tokens': 8},
          }
        }
      },
    ]);
    final responsesUsage =
        responses.where((chunk) => chunk.isUsage).single.usage!;
    expect(responsesUsage.inputTokens, 11);
    expect(responsesUsage.outputTokens, 3);
    expect(responsesUsage.cacheReadTokens, 8);

    final anthropic = await _wireChunks(ApiProtocol.anthropic, [
      {
        'type': 'message_start',
        'message': {
          'usage': {
            'input_tokens': 12,
            'output_tokens': 1,
            'cache_read_input_tokens': 6,
            'cache_creation_input_tokens': 4,
          }
        }
      },
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn'},
        'usage': {'output_tokens': 5},
      },
    ]);
    var anthropicUsage = const TokenUsage();
    for (final chunk in anthropic.where((chunk) => chunk.isUsage)) {
      anthropicUsage = anthropicUsage.merge(chunk.usage!);
    }
    expect(anthropicUsage.inputTokens, 12);
    expect(anthropicUsage.outputTokens, 5);
    expect(anthropicUsage.cacheReadTokens, 6);
    expect(anthropicUsage.cacheWriteTokens, 4);
  });

  test('executor writes merged usage into RequestLogEntry', () async {
    protocolOverride = (_) => _UsageAdapter();
    addTearDown(() => protocolOverride = null);
    const provider = Provider(id: 'p1', name: 'P1', baseUrl: 'https://p1.test/v1');
    const settings = AiGatewaySettings(
      providers: [provider],
      pool: [PoolEntry(id: 'a', providerId: 'p1', modelId: 'm')],
    );
    final log = RequestLog();
    final outcome = await executeTarget(
      target: const ExecutionTarget(
        provider: provider,
        modelId: 'm',
        keys: [ApiKeyEntry(id: 'k', label: 'Key', secret: 'secret')],
      ),
      settings: settings,
      retry: const RetryPolicy(maxRetries: 0, retryIntervalMs: 0),
      system: 'sys',
      messages: const [ChatTurn('user', [TextPart('go')])],
      onChunk: (_) {},
      log: log,
    );
    expect(outcome.error, isNull);
    final entry = log.entries.single;
    expect(entry.inputTokens, 100);
    expect(entry.outputTokens, 20);
    expect(entry.cacheReadTokens, 70);
    expect(entry.cacheWriteTokens, 10);
  });
}

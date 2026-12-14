import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart'
    show TextPart, ToolResultPart, partsToText;
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/reply_run.dart';
import 'package:paradise/data/conversation/reply_tool.dart';
import 'package:paradise/data/human/companion_conversation.dart';
import 'package:paradise/data/human/hub.dart';
import 'package:paradise/data/human/human_models.dart' show StatusKind;
import 'package:paradise/data/human/engine/proactive_queue.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/world_book/world_store.dart';
import 'package:paradise/l10n/errors.dart';
import 'package:paradise/l10n/x.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('missing model fails the user message without starting a run', () async {
    final fixture = await _Fixture.load();
    expect(await fixture.companion.humanReply(fixture.chat), isFalse);
    expect(fixture.chat.msgs.first.state, St.failed);
    expect(fixture.serviceRows, [L10n.current.aiSummaryNoNodes]);
    expect(fixture.runs, isEmpty);
  });

  test('tool rounds use shared ports and keep the configured pass cap',
      () async {
    final fixture = await _Fixture.load();
    fixture.maxPasses = 2;
    const memory = ToolCallPart(
        id: 'memory', name: 'memory', args: {'action': 'save', 'content': 'Likes tea'});
    const ask = ToolCallPart(id: 'ask', name: 'ask', args: {
      'question': ' Tea? ',
      'options': [' Green ', ' ', 'Black'],
      'type': ' MULTI ',
    });
    const workspace =
        ToolCallPart(id: 'workspace', name: 'read_file', args: {});
    late _Model model;
    model = _Model([
      (request) {
        expect(
            request.system, startsWith('Persona prompt\n\n# Tools'));
        expect(request.system, contains('# How you text'));
        expect(request.system, contains('plain newline'));
        expect(request.system, isNot(contains('<i-br')));
        expect(request.system, endsWith('Workspace prompt'));
        expect(fixture.preparedSystem, request.system);
        expect(fixture.preparedToken, same(request.cancel));
        expect(
            request.tools.map((spec) => spec.name),
            containsAll(
                ['memory', 'chat_action', 'send_card', 'ask', 'read_file', 'read_skill', 'draw']));
        request.onReasoning?.call('thinking');
        return const ConversationPass(toolCalls: [memory, ask]);
      },
      (request) {
        final results = request.messages.last.content.cast<ToolResultPart>();
        expect(results.map((result) => result.callId), ['memory', 'ask']);
        expect(results.last.result, 'Green');
        return const ConversationPass(toolCalls: [workspace]);
      },
      (request) {
        expect(request.tools.map((spec) => spec.name), containsAll(
            ['memory', 'chat_action', 'send_card', 'ask', 'read_file', 'read_skill', 'draw']));
        expect(request.system, startsWith('Persona prompt\n\n# Tools'));
        expect(partsToText(request.messages.last.content),
            contains('Wrap-up'));
        return const ConversationPass(text: 'finished');
      },
    ]);
    fixture.model = model;

    expect(await fixture.companion.humanReply(fixture.chat), isTrue);
    expect(fixture.hub.memory.items.single.content, 'Likes tea');
    expect(fixture.polls.single.kind, MsgKind.poll);
    expect(fixture.polls.single.data['q'], 'Tea?');
    expect(fixture.polls.single.data['opts'], ['Green', 'Black']);
    expect(fixture.polls.single.data['multi'], isTrue);
    expect(fixture.executed, ['memory', 'ask', 'read_file']);
    expect(fixture.reasoning, ['thinking']);
    expect(model.requests, hasLength(3));
    expect(model.requests.last.tools.map((spec) => spec.name), containsAll(
        ['memory', 'chat_action', 'send_card', 'ask', 'read_file', 'read_skill', 'draw']));
    expect(fixture.servingLookups, [true]);
    expect(fixture.runs, isEmpty);
    expect(fixture.serviceRows, isEmpty);
  });

  test(
      'overflow compaction keeps the proactive event and silence completes the task',
      () async {
    final fixture = await _Fixture.load();
    final task = fixture.hub.scheduler.schedule(
        chatId: fixture.chat.id, delayMs: 0, prompt: 'Check on the user');
    fixture.preparedTurns = [
      ChatTurn('user', const [TextPart('Original history')])
    ];
    fixture.compactedTurns = [
      ChatTurn('assistant', const [TextPart('Summary')])
    ];
    const node =
        ChainNode(id: 'primary', providerId: 'provider', modelId: 'model');
    fixture.model = _Model([
      (request) async {
        final turns = request.messages;
        final event = turns.last;
        expect(partsToText(turns.first.content), 'Original history');
        expect(partsToText(event.content), contains(task.prompt));
        await request.onCompact!(node);
        expect(fixture.compactNode, same(node));
        expect(fixture.compactToken, same(request.cancel));
        expect(turns, hasLength(2));
        expect(partsToText(turns.first.content), 'Summary');
        expect(partsToText(turns.last.content), contains(task.prompt));
        expect(partsToText(turns.last.content), contains('LIVE CONTEXT'));
        request.onText('<silent>');
        return const ConversationPass(text: '<silent>');
      },
    ]);

    await fixture.companion.triggerTaskNow(task.id);
    expect(task.status, TaskStatus.done);
    expect(task.note, 'the assistant chose to stay silent');
    expect(fixture.chat.msgs, hasLength(1));
    expect(fixture.serviceRows, isEmpty);
  });

  testWidgets('a failed stream releases its remaining bubble', (tester) async {
    final fixture = await _Fixture.load();
    const error = AiError(AiErrorKind.network, 'Lost connection');
    fixture.model = _Model([
      (request) {
        request.onText('Unfinished bubble');
        return const ConversationPass(text: 'Unfinished bubble', error: error);
      },
    ]);

    final reply = fixture.companion.humanReply(fixture.chat);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(await reply, isFalse);
    expect(fixture.chat.msgs.last.text, 'Unfinished bubble',
        reason: fixture.serviceRows.join('\n'));
    expect(fixture.serviceRows,
        [L10n.current.errorStoppedEarly(describeErrorL10n(error))]);
    expect(fixture.runs, isEmpty);
  });

  testWidgets(
      'interrupt drops queued and partial text without touching the replacement run',
      (tester) async {
    final fixture = await _Fixture.load();
    final first = Completer<ConversationPass>();
    final replacement = Completer<ConversationPass>();
    final model = _Model([
      (request) {
        request.onText('Queued bubble<i-br_500>Unclosed tail');
        return first.future;
      },
      (request) => replacement.future,
    ]);
    fixture.model = model;

    final oldReply = fixture.companion.humanReply(fixture.chat);
    await tester.pump();
    expect(fixture.runs, contains(fixture.chat.id),
        reason: fixture.serviceRows.join('\n'));
    final oldRun = fixture.runs[fixture.chat.id]!;
    expect(fixture.chat.typing, isTrue);
    fixture.companion.humanInterrupt(fixture.chat);
    expect(oldRun.cancelled, isTrue);
    expect(fixture.hub.interruptNotes[fixture.chat.id],
        'Queued bubble | Unclosed tail');
    expect(fixture.chat.typing, isFalse);
    expect(fixture.chat.human.status, StatusKind.online);
    expect(fixture.runs, isEmpty);

    final newReply = fixture.companion.humanReply(fixture.chat);
    await tester.pump();
    final newRun = fixture.runs[fixture.chat.id]!;
    expect(
        partsToText(model.requests.last.messages.last.content),
        contains('Queued bubble | Unclosed tail'));
    expect(fixture.hub.interruptNotes, isEmpty);
    model.requests.last.onReasoning!.call('replacement reasoning');
    final thinkingEnds = fixture.thinkingEnds;
    first.completeError(oldRun.token);
    expect(await oldReply, isFalse);
    expect(fixture.runs[fixture.chat.id], same(newRun));
    expect(fixture.thinkingEnds, thinkingEnds);

    fixture.chat.human.status = StatusKind.readNoReply;
    replacement.complete(const ConversationPass());
    expect(await newReply, isTrue);
    expect(fixture.chat.msgs, hasLength(1));
    expect(fixture.serviceRows, isEmpty);
    expect(fixture.runs, isEmpty);
  });

  test(
      'headless standalone clingy waits for a configured model before spending silence',
      () async {
    final fixture = await _Fixture.load(
        persona: Persona(
            name: 'Companion',
            prompt: '',
            color: 0,
            clingy: true,
            clingySilentMin: 5));
    fixture.hub.settings.enabled = false;
    final unavailable = _Model([], unavailable: 'No runnable route');
    fixture.model = unavailable;
    await fixture.companion.runDueHeadless();
    expect(fixture.chat.human.lastAiAt, 0);
    expect(unavailable.requests, isEmpty);

    final model = _Model([
      (request) {
        expect(request.tools, isNotEmpty);
        expect(request.onCompact, isNotNull);
        expect(request.system, startsWith('Persona prompt\n\n# Tools'));
        expect(partsToText(request.messages.last.content),
            contains('quiet for about 5 minutes'));
        request.onText('Still around?');
        return const ConversationPass(text: 'Still around?');
      },
    ]);
    fixture.model = model;
    await fixture.companion.runDueHeadless();
    await fixture.companion.runDueHeadless();
    expect(model.requests, hasLength(1));
    expect(fixture.servingLookups, [true, true]);
    expect(fixture.chat.msgs.last.text, 'Still around?');
    expect(fixture.chat.unread, 1);
    expect(fixture.chat.human.lastAiAt, greaterThan(0));
    expect(fixture.runs, isEmpty);
  });

  test('the system prefix is byte-identical across two turns and live context '
      'rides the user turn', () async {
    final fixture = await _Fixture.load();
    late _Model model;
    model = _Model([
      (request) {
        expect(request.system, isNot(contains('Current time')));
        expect(partsToText(request.messages.last.content),
            contains('LIVE CONTEXT'));
        request.onText('first');
        return const ConversationPass(text: 'first');
      },
      (request) {
        expect(request.system, model.requests.first.system);
        expect(partsToText(request.messages.last.content),
            contains('LIVE CONTEXT'));
        request.onText('second');
        return const ConversationPass(text: 'second');
      },
    ]);
    fixture.model = model;

    expect(await fixture.companion.humanReply(fixture.chat), isTrue);
    expect(await fixture.companion.humanReply(fixture.chat), isTrue);
    expect(model.requests, hasLength(2));
    expect(model.requests.last.system, model.requests.first.system);
  });

  test(
      'zero companion tools means no ghost tool instructions or sticker catalogue',
      () async {
    final fixture = await _Fixture.load();
    fixture.switches = const CapabilitySwitches(
      baseToolsEnabled: false,
      humanEngineEnabled: true,
      humanToolsEnabled: false,
      workspaceEnabled: false,
      mcpEnabled: false,
      skillsEnabled: false,
    );
    fixture.genToolsEnabled = false;
    final model = _Model([
      (request) {
        expect(request.tools, isEmpty);
        expect(request.system, isNot(contains('[m:')));
        final live = request.messages
            .expand((turn) => turn.content)
            .whereType<TextPart>()
            .map((part) => part.text)
            .join('\n');
        expect(live, contains('[LIVE CONTEXT'));
        expect(live, isNot(contains('chat_action')));
        expect(live, isNot(contains('memory action')));
        expect(live, isNot(contains('schedule action')));
        expect(live, isNot(contains('# Stickers')));
        expect(live, isNot(contains('send_sticker')));
        return const ConversationPass(text: 'hello');
      },
    ]);
    fixture.model = model;

    expect(await fixture.companion.humanReply(fixture.chat), isTrue);
    expect(model.requests, hasLength(1));
  });

  test('a pass with tool calls flushes its bubbles before the tool runs',
      () async {
    final fixture = await _Fixture.load();
    const call = ToolCallPart(id: 'workspace', name: 'read_file', args: {});
    final model = _Model([
      (request) {
        request.onText('先说过场');
        return const ConversationPass(text: '先说过场', toolCalls: [call]);
      },
      (request) {
        final results =
            request.messages.last.content.whereType<ToolResultPart>();
        expect(results.single.callId, 'workspace');
        return const ConversationPass(text: 'done');
      },
    ]);
    fixture.model = model;

    expect(await fixture.companion.humanReply(fixture.chat), isTrue);
    expect(fixture.executed, ['read_file']);
    expect(fixture.executeSaw.single, '先说过场');
  });

  test('a steering message queued mid-run becomes a user turn for the next pass',
      () async {
    final fixture = await _Fixture.load();
    const call = ToolCallPart(id: 'workspace', name: 'read_file', args: {});
    final model = _Model([
      (_) {
        fixture.runs[fixture.chat.id]!.steeringQueue.add('try the other file');
        return const ConversationPass(toolCalls: [call]);
      },
      (request) {
        expect(partsToText(request.messages.last.content),
            contains('try the other file'));
        expect(request.messages.last.role, 'user');
        return const ConversationPass(text: 'done');
      },
    ]);
    fixture.model = model;

    expect(await fixture.companion.humanReply(fixture.chat), isTrue);
    expect(fixture.serviceRows, [L10n.current.loopSteeringApplied]);
    expect(model.requests, hasLength(2));
  });

  test('switches trim the companion tool surface instead of leaving dead actions',
      () async {
    final fixture = await _Fixture.load();
    fixture.hub.settings
      ..proactive = false
      ..recall = false
      ..aiSaveSticker = false
      ..transferCards = false;
    late List<String> names;
    var chatActions = <dynamic>[];
    var cardKinds = <dynamic>[];
    fixture.model = _Model([
      (request) {
        names = request.tools.map((spec) => spec.name).toList();
        chatActions = (request.tools
                .singleWhere((spec) => spec.name == 'chat_action')
                .parameters['properties']['action']['enum'] as List)
            .cast<dynamic>();
        cardKinds = (request.tools
                .singleWhere((spec) => spec.name == 'send_card')
                .parameters['properties']['kind']['enum'] as List)
            .cast<dynamic>();
        request.onText('ok');
        return const ConversationPass(text: 'ok');
      },
    ]);

    expect(await fixture.companion.humanReply(fixture.chat), isTrue);
    expect(names, containsAll(['memory', 'chat_action', 'send_card', 'ask']));
    expect(names, isNot(contains('schedule')));
    for (final retired in const [
      'send_image',
      'send_video',
      'adjust_rating',
      'list_scheduled',
      'pin_message',
      'edit_message',
      'send_typo',
    ]) {
      expect(names, isNot(contains(retired)));
    }
    expect(chatActions, ['quote', 'send_sticker', 'set_status']);
    expect(cardKinds, isNot(contains('transfer')));
  });
}

typedef _Request = ({
  String system,
  List<ChatTurn> messages,
  List<ToolSpec> tools,
  AiCancel cancel,
  void Function(String) onText,
  void Function(String)? onReasoning,
  Future<void> Function(ChainNode?)? onCompact,
});

class _Model implements ConversationModel {
  _Model(this.steps, {this.unavailable});

  final List<FutureOr<ConversationPass> Function(_Request)> steps;
  final String? unavailable;
  final requests = <_Request>[];

  @override
  String? unavailableReason() => unavailable;

  @override
  Future<ConversationPass> runPass({
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required AiCancel cancel,
    required void Function(String) onText,
    void Function(String)? onReasoning,
    Future<void> Function(ChainNode?)? onCompact,
  }) async {
    final request = (
      system: system,
      messages: messages,
      tools: tools,
      cancel: cancel,
      onText: onText,
      onReasoning: onReasoning,
      onCompact: onCompact
    );
    requests.add(request);
    return steps[requests.length - 1](request);
  }
}

class _Fixture {
  _Fixture(this.hub, this.chat, WorldStore worldBooks) {
    hub.settings
      ..replyDelayMs = 0
      ..randomRange = 0
      ..proactive = false;
    companion = CompanionConversation(
      hub: () => hub,
      chats: () => [chat],
      latestChat: () => chat,
      activeRuns: runs,
      nextId: () => 'message-${++_messageCount}',
      openChatId: () => null,
      hapticsEnabled: () => false,
      advance: (chat, from, to) {
        for (final msg
            in chat.msgs.where((msg) => msg.out && msg.state == from)) {
          msg.state = to;
        }
      },
      save: () {},
      service: (_, text) => serviceRows.add(text),
      describe: (msg) => msg.text,
      systemPrompt: (_) => 'Persona prompt',
      preparedHistory: (_, system, {cancel}) async {
        preparedSystem = system;
        preparedToken = cancel;
        return preparedTurns;
      },
      compact: (_, node, {cancel}) async {
        compactNode = node;
        compactToken = cancel;
        return compactedTurns;
      },
      modelFor: (_, {trackServing = true}) {
        servingLookups.add(trackServing);
        return model;
      },
      thinkingFor: (_) => true,
      capabilitySwitches: (_) => switches,
      skillPrompt: (_) => '',
      maxPasses: () => maxPasses,
      canSeeImages: (_) => false,
      traceThinking: (_, delta) => reasoning.add(delta),
      endThinking: (_) => thinkingEnds++,
      workspaceTools: (chat, run) async {
        expectSync(runs[chat.id], same(run));
        return [_tool('read_file')];
      },
      workspacePrompt: (_) async => 'Workspace prompt',
      workspaceReadBytes: (_, __) async => throw StateError('no workspace'),
      skillToolFor: (_) => _tool('read_skill'),
      genTools: (chat, {required send, cancel}) {
        expectSync(cancel, same(runs[chat.id]!.token));
        return genToolsEnabled ? [_tool('draw')] : const [];
      },
      worldEditablePrompt: (_) => '',
      genPrompt: (_) => '',
      executeTool: (chat, run, call, table) async {
        expectSync(runs[chat.id], same(run));
        executed.add(call.name);
        executeSaw.add(chat.msgs.isEmpty ? '' : chat.msgs.last.text);
        final result = await table[call.name]!.run(call.args);
        return ToolResultPart(callId: call.id, name: call.name, result: result);
      },
      waitForPoll: (chat, poll, run) async {
        expectSync(runs[chat.id], same(run));
        expectSync(chat.msgs.last, same(poll));
        poll.data['closed'] = true;
        polls.add(poll);
        return 'Green';
      },
      cancelAskForChat: (_) {},
      worldBooks: worldBooks,
    );
  }

  final HumanHub hub;
  final Chat chat;
  late final CompanionConversation companion;
  final runs = <String, ConversationRun>{};
  final serviceRows = <String>[];
  final reasoning = <String>[];
  final executed = <String>[];
  final polls = <Msg>[];
  final servingLookups = <bool>[];
  int thinkingEnds = 0;
  int maxPasses = 8;
  CapabilitySwitches switches = const CapabilitySwitches(
    baseToolsEnabled: true,
    humanEngineEnabled: true,
    humanToolsEnabled: true,
    workspaceEnabled: true,
    mcpEnabled: false,
    skillsEnabled: true,
  );
  bool genToolsEnabled = true;
  final executeSaw = <String>[];
  int _messageCount = 0;
  _Model? model;
  String? preparedSystem;
  AiCancel? preparedToken;
  List<ChatTurn> preparedTurns = const [];
  List<ChatTurn>? compactedTurns;
  ChainNode? compactNode;
  AiCancel? compactToken;

  static HTool _tool(String name) => HTool(name, '', {}, (_) async => name);

  static Future<_Fixture> load({Persona? persona}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final chat = Chat(
      id: 'chat',
      persona: persona ?? Persona(name: 'Companion', prompt: '', color: 0),
      msgs: [
        Msg(
            id: 'user',
            text: 'Hello',
            out: true,
            state: St.sending,
            time: DateTime.now()
                .subtract(const Duration(hours: 1))
                .millisecondsSinceEpoch)
      ],
    );
    return _Fixture(
        await HumanHub.load(prefs), chat, await WorldStore.load(prefs));
  }
}

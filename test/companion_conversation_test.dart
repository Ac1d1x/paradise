import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart'
    show ToolCallPart, ToolResultPart, partsToText;
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/conversation/conversation_history.dart';
import 'package:paradise/data/human/engine/bubble_splitter.dart';
import 'package:paradise/data/human/engine/human_live_context.dart';
import 'package:paradise/data/human/engine/proactive_queue.dart';
import 'package:paradise/data/human/human_mode.dart';
import 'package:paradise/data/human/human_models.dart' show StatusKind;
import 'package:paradise/data/human/sticker_lib.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/speech_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/errors.dart';
import 'package:paradise/l10n/x.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/ai_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory dir;
  final opened = <Store>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('unified_pipeline_test');
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    protocolOverride = null;
    for (final s in opened.reversed) {
      try {
        await s.shutdownForReplace();
      } catch (_) {}
    }
    opened.clear();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  Future<(Store, AiConfig)> boot({bool withModel = true}) async {
    final store = await Store.load(dbPath: p.join(dir.path, 'paradise.db'));
    opened.add(store);
    final ai = await AiConfig.load();
    if (withModel) {
      seedTestAi(ai, modelId: 'test-model', contextWindow: 128000, vision: true);
    }
    store.attachAi(ai);
    store.human!.settings
      ..replyDelayMs = 0
      ..pauseBaseMs = 0
      ..jitter = 0
      ..inboundDebounceMs = 0;
    return (store, ai);
  }

  test('voice lines survive chunks, long lines and single-bubble mode', () {
    const line = '[voice: A long sentence. A second one!]';
    for (final enabled in [true, false]) {
      final splitter = BubbleSplitter(enabled: enabled, autoSplitChars: 12);
      expect([
        ...splitter.push('Hi\n[voi'),
        ...splitter.push(line.substring(4)),
        ...splitter.push('\nBye\n[voice: ok]'),
        ...splitter.finish(),
      ], [
        'Hi',
        line,
        'Bye',
        '[voice: ok]'
      ]);
    }
    const code = '```text\n[voice: sample]\n```';
    expect(splitBubbleText(code), [code]);
    expect(splitBubbleText('see [voice: sample]'), ['see [voice: sample]']);
  });

  test('voice history is stable before and after audio is cached', () {
    final m = Msg(
        id: 'voice',
        out: false,
        text: '',
        time: 1,
        kind: MsgKind.music,
        data: {'voice': true, 'text': '晚安啦', 'path': ''});
    String describe() =>
        describeConversationMessage(m, stickerMeaning: (_) => '');
    expect(describe(), '[Voice: 晚安啦]');
    m.data.addAll({'path': 'voice.mp3', 'size': 42});
    expect(describe(), '[Voice: 晚安啦]');
  });

  test('inline voice is one request, lazy, and persists through SQLite',
      () async {
    final (store, _) = await boot();
    final chat = store.createChat('Ada', '');
    store.addOut(chat, text: 'hi');
    var calls = 0;
    String system = '';
    final adapter = _ScriptedClient([
      (req) {
        calls++;
        system = req.system;
        return [
          const StreamChunk.text('[voice: ]\n[voi'),
          const StreamChunk.text('ce: 晚安啦]')
        ];
      },
    ]);
    protocolOverride = (_) => adapter;
    expect(await store.humanReply(chat), isTrue);
    expect(calls, 1);
    expect(system, contains('[voice:'));
    final voice = chat.msgs.last;
    expect(voice.kind, MsgKind.music);
    expect(voice.data['durationMs'], greaterThan(0));
    expect(voice.data['voice'], isTrue);
    expect(voice.data['text'], '晚安啦');
    expect(voice.data['path'], '');
    expect(chat.msgs, hasLength(2));
    await store.flush();
    final db = await openDatabase(p.join(dir.path, 'paradise.db'));
    final rows = await db.query('messages',
        where: 'chat_id = ?', whereArgs: [chat.id], orderBy: 'ord');
    expect(rows.last['data'], contains('晚安啦'));
    store.speechConfig.setVoiceBubbles(false);
    expect(store.humanMode.staticEnginePrompt(chat.id),
        isNot(contains('[voice:')));
  });

  test('voice-only reads the visible bubble once after a successful reply', () async {
    final (store, _) = await boot();
    final chat = store.createChat('Ada', '');
    final spoken = <String>[];
    final heard = Completer<void>();
    const channel = MethodChannel('flutter_tts');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'speak') {
        spoken.add(call.arguments as String);
        if (!heard.isCompleted) heard.complete();
      }
      return 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    store.speechConfig.setAutoSpeak(AutoSpeak.voiceOnly);
    store.openId = chat.id;
    final client = _ScriptedClient([
      (_) => [const StreamChunk.text('hello\n[voice: one]')],
      (_) => [const StreamChunk.text('[voice: two]')],
      (_) => [const StreamChunk.text('[voice: three]')],
    ]);
    protocolOverride = (_) => client;
    store.addOut(chat, text: 'hi');
    expect(await store.humanReply(chat), isTrue);
    await heard.future.timeout(const Duration(seconds: 3));
    store.setForeground(false);
    store.addOut(chat, text: 'more');
    expect(await store.humanReply(chat), isTrue);
    expect(chat.msgs.last.voiceText, 'two');
    store.speechConfig.setVoiceBubbles(false);
    store.addOut(chat, text: 'again');
    expect(await store.humanReply(chat), isTrue);
    expect(chat.msgs.last.text, 'three');
    expect(spoken, ['one']);
  });

  test('trace updates and human bubbles preserve older SQLite rows', () async {
    final (store, _) = await boot();
    final a = store.createChat('a', '');
    final b = store.createChat('b', '');
    store.humanSay(a, 'keep');
    await store.flush();
    final db = await openDatabase(p.join(dir.path, 'paradise.db'));
    await db.execute("CREATE TRIGGER guard BEFORE DELETE ON messages WHEN OLD.ord = 0 BEGIN SELECT RAISE(ABORT, 'history rewritten'); END");
    store.traceThinking(a, 'a');
    store.traceThinking(b, 'b');
    await store.flush();
    store.traceThinking(a, '2');
    store.endThinking(a);
    expect(b.msgs.last.data['state'], 'run');
    store.endThinking(b);
    store.humanSay(a, 'next');
    await store.flush();
    final rows = await db.query('messages', where: 'chat_id = ?',whereArgs:[a.id],orderBy:'ord');
    expect(rows, hasLength(3));
    expect(rows[1]['data'], contains('a2'));
  });

  test('missing model fails user message cleanly without leaving an active run',
      () async {
    final (store, _) = await boot(withModel: false);
    final chat = store.createChat('Ada', 'be kind');
    store.addOut(chat, text: 'hi');

    expect(await store.humanReply(chat), isFalse);
    expect(chat.msgs.first.state, St.failed);
    expect(chat.msgs.where((m) => m.service).last.text,
        L10n.current.aiSummaryNoNodes);
    expect(store.busy(chat), isFalse);
  });

  test('zero-roundtrip inline sticker, inline reply quote, and remind tool work',
      () async {
    final (store, _) = await boot();
    store.human!.stickers.items.add(UserSticker(
      id: 'stk_happy',
      kind: StickerKind.emoji,
      value: '🥳',
      emotion: 'happy',
      tags: ['celebrate'],
    ));
    final chat = store.createChat('Ada', 'be kind');
    final u1 = store.addOut(chat, text: 'Remind me in 30 mins');
    final short = HumanModePlugin.shortId(u1.id);

    final seenTools = <List<String>>[];
    final adapter = _ScriptedClient([
      (req) {
        seenTools.add(req.tools.map((t) => t.name).toList());
        expect(req.system, contains('# How you text'));
        expect(req.system, isNot(contains('inner monologue')));
        expect(req.system, contains('[sticker:'));
        expect(req.system, isNot(contains('<i-br')));
        return [
          const StreamChunk.tool(ToolCallPart(
            id: 'c1',
            name: 'remind',
            args: {'action': 'set', 'in_minutes': 30, 'note': 'Check tea'},
          )),
        ];
      },
      (req) {
        final results =
            req.messages.last.content.whereType<ToolResultPart>().toList();
        expect(results.single.result, contains('Reminder '));
        return [
          StreamChunk.text('[reply:$short] Got it!\n[sticker: happy]\n[sticker: nonexistent]'),
        ];
      },
    ]);
    protocolOverride = (_) => adapter;

    expect(await store.humanReply(chat), isTrue);
    expect(seenTools.first, ['ask', 'remind', 'send_card', 'web_fetch', 'web_search']);
    expect(store.human!.scheduler.open(chatId: chat.id), hasLength(1));

    final aiMsgs = chat.msgs.where((m) => !m.out && !m.service).toList();
    expect(aiMsgs, hasLength(2));
    expect(aiMsgs[0].text, 'Got it!');
    expect(aiMsgs[0].reply, u1.id);
    expect(aiMsgs[1].kind, MsgKind.sticker);
    expect(aiMsgs[1].data['sid'], 'stk_happy');
  });

  test('BubbleSplitter protects lists, tables, and code fences while splitting prose',
      () {
    const input = 'Hey there\n'
        '- first item\n'
        '- second item\n'
        '\n'
        'Done! [sticker: happy]';
    final parts = splitBubbleText(input);
    expect(parts, [
      'Hey there',
      '- first item\n- second item',
      'Done!',
      '[sticker: happy]',
    ]);
  });

  test('switches cleanly trim remind and transfer while keeping send_card',
      () async {
    final (store, _) = await boot();
    store.human!.settings
      ..proactive = false
      ..transferCards = false;
    final chat = store.createChat('Ada', 'be kind');
    store.addOut(chat, text: 'hello');

    late List<ToolSpec> captured;
    final client = _ScriptedClient([
      (req) {
        captured = req.tools;
        return [const StreamChunk.text('ok')];
      }
    ]);
    protocolOverride = (_) => client;

    expect(await store.humanReply(chat), isTrue);
    final names = captured.map((t) => t.name).toList();
    expect(names, isNot(contains('remind')));
    expect(names, isNot(contains('memory')));
    expect(names, isNot(contains('chat_action')));
    final sendCard = captured.singleWhere((t) => t.name == 'send_card');
    expect(
      sendCard.parameters['properties']['kind']['enum'],
      isNot(contains('transfer')),
    );
  });

  test('system prefix stays byte-identical across turns while live context rides user turn',
      () async {
    final (store, _) = await boot();
    final chat = store.createChat('Ada', 'be kind');
    store.addOut(chat, text: 'first hi');

    final systems = <String>[];
    final lastTurns = <String>[];
    final client = _ScriptedClient([
      (req) {
        systems.add(req.system);
        lastTurns.add(partsToText(req.messages.last.content));
        return [const StreamChunk.text('reply 1')];
      },
      (req) {
        systems.add(req.system);
        lastTurns.add(partsToText(req.messages.last.content));
        return [const StreamChunk.text('reply 2')];
      },
    ]);
    protocolOverride = (_) => client;

    expect(await store.humanReply(chat), isTrue);
    store.addOut(chat, text: 'second hi');
    expect(await store.humanReply(chat), isTrue);

    expect(systems, hasLength(2));
    expect(systems[0], isNot(contains('Current time')));
    expect(systems[1], systems[0]);
    expect(lastTurns[0], contains('[Now:'));
    expect(lastTurns[1], contains('[Now:'));
  });

  test('live clock expands only for gaps, quiet hours, reminders, drafts and wakes', () async {
    final (store, _) = await boot();
    final chat = store.createChat('Ada', '');
    final hub = store.human!;
    var now = DateTime(2026, 12, 17, 14, 3).millisecondsSinceEpoch;
    final live = HumanLiveContext(hub: hub, nowMs: () => now);
    String build([ScheduledTask? task]) => live.build(chat, task: task,
        remindEnabled: true, hasAnyTools: false);
    chat.human.noteAi(now - 14 * 60000);
    chat.human.noteUser(now);
    expect(build(), '[Now: 2026-12-17 14:03 Thu]');
    now += 60000;
    expect(build(), '[Now: 2026-12-17 14:04 Thu | gap: 15m]');
    hub.interruptNotes[chat.id] = 'unsent';
    final task = hub.scheduler.schedule(chatId: chat.id, delayMs: 60000,
        prompt: 'tea', now: now);
    expect(build(), allOf(contains('tea'), contains('unsent')));
    expect(build(), isNot(contains('unsent')));
    task.status = TaskStatus.firing;
    expect(build(task), allOf(contains('tea'), contains('Quiet'), contains('Nobody')));
    now = DateTime(2026, 12, 17, 23, 3).millisecondsSinceEpoch;
    expect(build(), contains('Quiet'));
  });

  test('local sticker cooldown counts replies and inline numbers resolve', () async {
    final (store, _) = await boot();
    final chat = store.createChat('Ada', '');
    store.human!.settings.stickerFreq = 0.5;
    store.human!.stickers.items.add(UserSticker(id: 'smile',
        kind: StickerKind.emoji, value: '🙂', emotion: 'smile'));
    final client = _ScriptedClient([
      for (var i = 0; i < 3; i++)
        (_) => [const StreamChunk.text('[reply:1] text\n[sticker: smile]\n[sticker: smile]')],
    ]);
    protocolOverride = (_) => client;
    final first = store.addOut(chat, text: 'earlier');
    for (final count in [1, 1, 2]) {
      store.addOut(chat, text: 'more');
      await store.humanReply(chat);
      expect(chat.msgs.where((m) => m.kind == MsgKind.sticker), hasLength(count));
      expect(chat.msgs.lastWhere((m) => !m.out && m.kind == MsgKind.text).reply, first.id);
    }
  });

  test('stop during inbound debounce leaves a retryable message', () async {
    final (store, _) = await boot();
    addTearDown(store.shutdownForReplace);
    store.human!.settings.inboundDebounceMs = 5000;
    final chat = store.createChat('Ada', '');
    store.send(chat, 'Hello');
    store.stop(chat);
    expect(chat.msgs.single.state, St.failed);
  });

  for (final action in ['answer', 'delete', 'stop', 'restore']) {
    test('ask resumes the actual tool loop on $action', () async {
      final (store, _) = await boot();
      addTearDown(store.shutdownForReplace);
      final chat = store.createChat('Ada', 'be kind');
      store.human!.settings.splitEngineEnabled = action != 'answer';
      final bytes = await store.exportBackupArchive();
      store.addOut(chat, text: 'ask me');
      String? answer;
      final client = _ScriptedClient([
        (_) => [
              const StreamChunk.tool(
                  ToolCallPart(id: 'question', name: 'ask', args: {
                'question': 'Drink?',
                'options': ['tea', 'coffee'],
              }))
            ],
        (req) {
          answer = req.messages.last.content
              .whereType<ToolResultPart>()
              .single
              .result;
          return [const StreamChunk.text('Understood')];
        },
      ]);
      protocolOverride = (_) => client;
      final result = store.humanReply(chat);
      Future<Msg> waitForCard() async {
        while (!chat.msgs.any((m) => m.data['ask'] == true)) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return chat.msgs.firstWhere((m) => m.data['ask'] == true);
      }

      final card = await waitForCard().timeout(const Duration(seconds: 3));
      switch (action) {
        case 'answer':
          store.send(chat, 'juice');
          expect(card.data['custom'], 'juice');
        case 'delete':
          store.deleteMsg(chat, card);
        case 'stop':
          store.stop(chat);
        case 'restore':
          await store
              .importBackupArchive(bytes, overwrite: true)
              .timeout(const Duration(seconds: 3));
          expect(store.chats.single, isNot(same(chat)));
      }
      final resumed = await result.timeout(const Duration(seconds: 3));
      expect(resumed, action == 'answer' || action == 'delete');
      expect(card.data['closed'], true);
      expect(store.busy(chat), false);
      if (action == 'answer') {
        expect(answer, contains('juice'));
        expect(chat.msgs.lastWhere((m) => m.out).state, St.read);
      }
      if (action == 'delete') expect(answer, contains('deleted'));
    });
  }

  test('plain proactive silence does not deliver a literal marker', () async {
    final (store, _) = await boot();
    addTearDown(store.shutdownForReplace);
    final chat = store.createChat('Ada', '');
    store.human!.settings.splitEngineEnabled = false;
    final task = store.human!.scheduler
        .schedule(chatId: chat.id, delayMs: 0, prompt: 'x', urgent: true);
    final client = _ScriptedClient([
      (_) => [const StreamChunk.text('<sil'), const StreamChunk.text('ent>')]
    ]);
    protocolOverride = (_) => client;
    await store.humanTick();
    expect(task.open, true);
    expect(task.note, contains('silent'));
    expect(chat.human.consecutiveProactive, 0);
    expect(chat.msgs, isEmpty);
  });

  test('proactive task silence completes cleanly without error rows', () async {
    final (store, _) = await boot();
    final chat = store.createChat('Ada', 'be kind');
    store.human!.settings.quiet = false;
    final task = store.human!.scheduler.schedule(
      chatId: chat.id,
      delayMs: 0,
      prompt: 'Check in',
    );
    final client = _ScriptedClient([
      (req) {
        expect(partsToText(req.messages.last.content), contains('Check in'));
        return [const StreamChunk.text('<silent>')];
      }
    ]);
    protocolOverride = (_) => client;

    await store.triggerTaskNow(task.id);
    expect(task.status, TaskStatus.pending);
    expect(task.failures, 0);
    expect(chat.human.consecutiveProactive, 0);
    expect(task.note, 'the assistant chose to stay silent');
    expect(chat.msgs.where((m) => m.service), isEmpty);
  });

  test('failed stream releases partial bubble and reports error', () async {
    final (store, _) = await boot();
    final chat = store.createChat('Ada', 'be kind');
    store.addOut(chat, text: 'hi');
    const error = AiError(AiErrorKind.network, 'Lost connection');
    protocolOverride = (_) => _ThrowingClient('Halfway text', error);

    expect(await store.humanReply(chat), isFalse);
    expect(chat.msgs.first.state, St.failed);
    final texts = chat.msgs.where((m) => !m.out && !m.service).map((m) => m.text);
    expect(texts, contains('Halfway text'));
    expect(
      chat.msgs.where((m) => m.service).map((m) => m.text),
      contains(L10n.current.errorStoppedEarly(describeErrorL10n(error))),
    );
  });

  test('interrupt drops queued tail into interruptNotes and clears typing',
      () async {
    final (store, _) = await boot();
    store.human!.settings.replyDelayMs = 5000;
    final chat = store.createChat('Ada', 'be kind');
    store.addOut(chat, text: 'hi');

    final hold = Completer<void>();
    protocolOverride = (_) => _BlockingClient('Queued line\nPending tail', hold);

    final runFuture = store.humanReply(chat);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(store.busy(chat), isTrue);

    store.humanInterrupt(chat);
    hold.complete();
    expect(await runFuture, isFalse);
    expect(store.busy(chat), isFalse);
    expect(chat.typing, isFalse);
    expect(chat.human.status, StatusKind.online);
    expect(store.human!.interruptNotes[chat.id],
        'Queued line | Pending tail');
  });

  test('ToolCenter deny blocks remind execution cleanly', () async {
    final (store, _) = await boot();
    store.tools.setPerm('remind', ToolPerm.deny);
    final chat = store.createChat('Ada', 'be kind');
    store.addOut(chat, text: 'remind me in 10 mins');

    String? toolOutput;
    final client = _ScriptedClient([
      (_) => [
            const StreamChunk.tool(ToolCallPart(
              id: 'c1',
              name: 'remind',
              args: {'action': 'set', 'in_minutes': 10, 'note': 'ping'},
            )),
          ],
      (req) {
        toolOutput =
            req.messages.last.content.whereType<ToolResultPart>().single.result;
        return [const StreamChunk.text('okay')];
      },
    ]);
    protocolOverride = (_) => client;

    expect(await store.humanReply(chat), isTrue);
    expect(toolOutput, contains('unknown tool remind'));
    expect(store.human!.scheduler.open(chatId: chat.id), isEmpty);
  });
}

class _ScriptedClient implements ProtocolClient {
  _ScriptedClient(this._steps);
  final List<List<StreamChunk> Function(ModelRequest)> _steps;
  var _index = 0;

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    final step = _steps[_index++];
    for (final chunk in step(req)) {
      yield chunk;
    }
  }
}

class _ThrowingClient implements ProtocolClient {
  _ThrowingClient(this.partial, this.error);
  final String partial;
  final AiError error;

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    yield StreamChunk.text(partial);
    throw error;
  }
}

class _BlockingClient implements ProtocolClient {
  _BlockingClient(this.text, this.hold);
  final String text;
  final Completer<void> hold;

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    yield StreamChunk.text(text);
    await hold.future;
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/compaction.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/conversation/conversation_history.dart';
import 'package:paradise/data/daily_consolidation.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/recall/recall_models.dart';
import 'package:paradise/data/recall/recall_distill_result.dart';
import 'package:paradise/data/settings/store_settings.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/ai/tokenizer.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/ai_fixture.dart';

class _RecordingClient implements ProtocolClient {
  _RecordingClient(this.handler);

  final String Function(ModelRequest req) handler;
  final requests = <ModelRequest>[];

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    requests.add(req);
    yield StreamChunk.text(handler(req));
  }
}

class _GatedDistillationClient implements ProtocolClient {
  final distillationStarted = Completer<void>();
  final releaseDistillation = Completer<void>();
  int compactCalls = 0;

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    if (req.system.contains('summarize chat transcripts')) {
      compactCalls++;
      yield const StreamChunk.text('Earlier summary of seeds.');
      return;
    }
    if (req.system.contains('Update structured recall cards')) {
      if (!distillationStarted.isCompleted) distillationStarted.complete();
      await releaseDistillation.future;
      yield const StreamChunk.text('{"atoms":[]}');
      return;
    }
    yield const StreamChunk.text('Fresh reply with updated memory!');
  }
}

class _SerialDistillationClient implements ProtocolClient {
  final starts = <Completer<void>>[];
  final releases = <Completer<void>>[];
  int active = 0;
  int maxActive = 0;

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    if (!req.system.contains('Update structured recall cards')) {
      yield const StreamChunk.text('ok');
      return;
    }
    final started = Completer<void>();
    final release = Completer<void>();
    starts.add(started);
    releases.add(release);
    active++;
    if (active > maxActive) maxActive = active;
    started.complete();
    await release.future;
    active--;
    yield const StreamChunk.text('{"atoms":[]}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('context_consolidation_test');
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    protocolOverride = null;
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  Future<(Store, AiConfig)> boot({int contextWindow = 128000}) async {
    final store = await Store.load(dbPath: p.join(dir.path, 'paradise.db'));
    final ai = await AiConfig.load();
    seedTestAi(
      ai,
      modelId: 'test-model',
      contextWindow: contextWindow,
      vision: true,
    );
    store.attachAi(ai);
    store.human!.settings
      ..enabled = true
      ..replyDelayMs = 0
      ..pauseBaseMs = 0
      ..jitter = 0
      ..inboundDebounceMs = 0;
    return (store, ai);
  }

  group('CompactionSettings & reasoning-off invariants', () {
    test('triggerRatio supports 10%-90% and clamps out-of-range values', () {
      for (final pct in const [10, 20, 30, 40, 50, 60, 70, 80, 90]) {
        final parsed = CompactionSettings.fromJson({'triggerRatio': pct / 100});
        expect((parsed.triggerRatio * 100).round(), pct);
      }
      expect(
        CompactionSettings.fromJson({'triggerRatio': 0.02}).triggerRatio,
        0.10,
      );
      expect(
        CompactionSettings.fromJson({'triggerRatio': 0.99}).triggerRatio,
        0.90,
      );
    });

    test('compactHistory and MemoryDistiller both force ReasoningEffort.off',
        () async {
      final (store, _) = await boot();
      final client = _RecordingClient((req) {
        if (req.system.contains('JSON')) {
          return '{"atoms":[],"core":"Friendly","monologue":"Calm."}';
        }
        return 'Concise summary.';
      });
      protocolOverride = (_) => client;

      final chat = store.createChat('Ada', 'be kind');
      for (var i = 0; i < 10; i++) {
        chat.msgs.add(Msg(
          id: 'm$i',
          out: i.isEven,
          text: 'message content $i with enough words to summarize cleanly',
          time: 1000 + i * 1000,
        ));
      }

      final report = await store.compactForTest(chat);
      expect(report.ok, isTrue);
      final result = await store.distillRecallResult(chat, manual: true);
      expect(result.status, RecallDistillStatus.updated);

      expect(client.requests, hasLength(2));
      for (final req in client.requests) {
        expect(req.params.reasoning, ReasoningEffort.off);
      }
      expect(store.compactionOf(chat.id), isNull);
    });
  });

  test(
      'persona memory access filters static and historical recall and monologue never enters context',
      () async {
    final (store, _) = await boot();
    final chat = store.createChat('Ada', 'be kind');
    await store.saveRecallProfile(
        RecallProfile('global', core: 'Global fact', version: 2));
    await store.saveRecallProfile(RecallProfile(chat.id,
        core: 'Role fact', monologue: 'Secret inner thought', version: 2));
    await store.saveRecallAtom(RecallAtom(
        id: 'a',
        scope: chat.id,
        kind: RecallKind.fact,
        text: 'Remembered detail',
        createdAt: 1,
        updatedAt: 1));
    chat.msgs.add(Msg(id: 'q', out: true, text: 'hello', time: 1, data: {
      'recallSnapshot': [
        {'id': 'a', 'scope': chat.id, 'text': 'Remembered detail'}
      ]
    }));

    var system = store.worldSystemPromptFor(chat);
    expect(system, contains('Role fact'));
    expect(system, contains('Global fact'));
    expect(system, isNot(contains('Secret inner thought')));
    var turns = await store.worldPreparedHistoryFor(chat);
    expect(turns.map((turn) => partsToText(turn.content)).join(' '),
        contains('Remembered detail'));

    store.setRecallSettings(store.recallSettings.copyWith(enabled: false));
    expect(store.worldSystemPromptFor(chat), isNot(contains('Role fact')));
    turns = await store.worldPreparedHistoryFor(chat);
    expect(turns.map((turn) => partsToText(turn.content)).join(' '),
        isNot(contains('Remembered detail')));
    store.setRecallSettings(store.recallSettings.copyWith(enabled: true));
    chat.persona.memoryAccess = MemoryAccess.isolated;
    system = store.worldSystemPromptFor(chat);
    expect(system, contains('Role fact'));
    expect(system, isNot(contains('Global fact')));
    turns = await store.worldPreparedHistoryFor(chat);
    expect(turns.map((turn) => partsToText(turn.content)).join(' '),
        contains('Remembered detail'));

    chat.persona.memoryAccess = MemoryAccess.off;
    expect(store.worldSystemPromptFor(chat), isNot(contains('Role fact')));
    turns = await store.worldPreparedHistoryFor(chat);
    expect(turns.map((turn) => partsToText(turn.content)).join(' '),
        isNot(contains('Remembered detail')));
  });

  test('manual batches and automatic catch-up honor live recall policy',
      () async {
    final (store, _) = await boot();
    addTearDown(store.shutdownForReplace);
    store.setRecallSettings(store.recallSettings
        .copyWith(autoDistillOnCompact: false, distillBatchLimit: 20));
    store.setCompaction(
        store.compaction.copyWith(providerId: 't', modelId: 'test-model'));
    final chat = store.createChat('Ada', 'p');
    for (var i = 1; i <= 46; i++) {
      chat.msgs.add(Msg(id: 'm$i', out: i.isOdd, text: 'message $i', time: i));
    }
    const cp = Compaction(
        summary: 'summary',
        upToMessageId: 'm45',
        upToTimestamp: 45,
        reasoningDigest: '',
        createdAt: 46);
    await store.restoreChatState(chat, {'checkpoint': cp.toJson()}, () {});
    final client = _RecordingClient((_) => '{"atoms":[]}');
    protocolOverride = (_) => client;
    store.checkpointCommitted(chat);
    await store.recallCoordinator.waitForAutomatic();
    expect(client.requests, isEmpty);
    final firstBatch = await store.distillRecallResult(chat, manual: true);
    expect(firstBatch.status, RecallDistillStatus.processed);
    expect(firstBatch.processedMessages, 20);
    expect(store.recallStore!.profile(chat.id).distilledThrough, 'm20');
    store.setRecallSettings(store.recallSettings.copyWith(enabled: false));
    expect(await store.distillRecall(chat, manual: true), isFalse);
    expect(store.compactionOf(chat.id)?.summary, 'summary');
    store.setRecallSettings(store.recallSettings
        .copyWith(enabled: true, autoDistillOnCompact: true));
    await store.recallCoordinator.waitForAutomatic();
    expect(client.requests, hasLength(3));
    expect(store.recallStore!.profile(chat.id).distilledThrough, 'm45');
  });

  test('roles that prohibit model fallback report noModel', () async {
    final (store, _) = await boot();
    addTearDown(store.shutdownForReplace);
    final chat = store.createChat('Ada', 'p',
        modelProvider: 'missing',
        modelId: 'private-model',
        modelFallback: false);
    chat.msgs.add(Msg(id: 'm1', out: true, text: 'private detail', time: 1));
    const checkpoint = Compaction(
        summary: 'summary',
        upToMessageId: 'm1',
        reasoningDigest: '',
        createdAt: 2);
    await store.restoreChatState(
        chat, {'checkpoint': checkpoint.toJson()}, () {});
    final result = await store.distillRecallResult(chat, manual: true);
    expect(result.status, RecallDistillStatus.noModel);
    expect(store.recallStore!.profile(chat.id).distilledThrough, isEmpty);
  });

  test('automatic distillation is globally limited to one active chat',
      () async {
    final (store, _) = await boot();
    addTearDown(store.shutdownForReplace);
    final chats = [store.createChat('Ada', 'p'), store.createChat('Bea', 'p')];
    for (var i = 0; i < chats.length; i++) {
      final chat = chats[i];
      chat.msgs.add(Msg(id: 'm$i', out: true, text: 'detail $i', time: i + 1));
      final checkpoint = Compaction(
          summary: 'summary',
          upToMessageId: 'm$i',
          reasoningDigest: '',
          createdAt: i + 2);
      await store.restoreChatState(
          chat, {'checkpoint': checkpoint.toJson()}, () {});
    }
    final client = _SerialDistillationClient();
    protocolOverride = (_) => client;
    store.checkpointCommitted(chats[0]);
    store.checkpointCommitted(chats[1]);
    while (client.starts.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await client.starts.first.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(client.starts, hasLength(1));
    client.releases.first.complete();
    while (client.starts.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await client.starts[1].future;
    expect(client.maxActive, 1);
    client.releases[1].complete();
    await Future.wait(chats.map((chat) => store.memoryGardener.idle(chat.id)));
    expect(client.maxActive, 1);
  });

  group('Compaction checkpoint anchor & lifecycle safety', () {
    test(
        'deleting anchor message falls back to upToTimestamp without duplicating history',
        () {
      final history = [
        for (var i = 0; i < 10; i++)
          HistoryItem(
            id: 'm$i',
            role: i.isEven ? 'user' : 'assistant',
            content: 'body $i',
            time: (i + 1) * 1000,
          ),
      ];
      const checkpoint = Compaction(
        summary: 'Summary through m3.',
        upToMessageId: 'm3',
        upToTimestamp: 4000,
        reasoningDigest: '',
        createdAt: 5000,
      );

      // Delete the exact anchor message m3.
      final withoutAnchor = history.where((h) => h.id != 'm3').toList();
      final turns = assembleTurns(withoutAnchor, checkpoint);
      final texts = [for (final t in turns) partsToText(t.content)];

      expect(texts.first, contains('Summary through m3.'));
      expect(texts.join('\n'), isNot(contains('body 0')));
      expect(texts.join('\n'), isNot(contains('body 2')));
      expect(texts[1], 'body 4');
      expect(texts.last, 'body 9');
    });

    test('merged bubbles advance the checkpoint through the last persisted row',
        () async {
      final (store, _) = await boot();
      final chat = store.createChat('Ada', '');
      final client = _RecordingClient((_) => 'summary');
      protocolOverride = (_) => client;
      chat.msgs.addAll([
        Msg(id: 'q', out: true, text: 'question', time: 1),
        Msg(id: 'first', out: false, text: 'part one', time: 2),
        Msg(id: 'last', out: false, text: 'part two', time: 3),
        for (var i = 0; i < 6; i++)
          Msg(id: 'live$i', out: i.isEven, text: 'live$i', time: i + 4),
      ]);
      final report = await store.compactForTest(chat);
      expect(report.ok, isTrue);
      expect(store.compactionOf(chat.id), isNull);
      expect(report.folded, 2);
      expect(report.kept, 6);
      const cp = Compaction(
          summary: 'summary',
          upToMessageId: 'last',
          upToTimestamp: 3,
          reasoningDigest: '',
          createdAt: 4);
      await store.restoreChatState(chat, {'checkpoint': cp.toJson()}, () {});
      final turns = await store.worldPreparedHistoryFor(chat);
      expect(turns.skip(1).map((turn) => turn.sourceId),
          [for (var i = 0; i < 6; i++) 'live$i']);
      expect(store.humanMode.findMsg(chat, '1')?.id, 'live0');
    });

    test('clearHistory and deleteChat clear persisted compaction checkpoints',
        () async {
      final (store, _) = await boot();
      final c1 = store.createChat('Ada', 'be kind');
      final c2 = store.createChat('Bea', 'be kind');
      const cp = Compaction(
        summary: 'Old summary',
        upToMessageId: 'm1',
        upToTimestamp: 1000,
        reasoningDigest: '',
        createdAt: 2000,
      );
      for (final c in [c1, c2]) {
        c.msgs.add(Msg(id: 'm1', out: true, text: 'anchor', time: 1000));
        await store.restoreChatState(c, {'checkpoint': cp.toJson()}, () {});
        expect(store.compactionOf(c.id), isNotNull);
      }

      store.clearHistory(c1);
      expect(store.compactionOf(c1.id), isNull);

      store.deleteChat(c2);
      expect(store.compactionOf(c2.id), isNull);
    });
  });

  group('Attachment history', () {
    test('old image preferences are inert on load, import and export',
        () async {
      SharedPreferences.setMockInitialValues({'historyImages': 'obsolete'});
      final settings = StoreSettings(
        prefs: await SharedPreferences.getInstance(),
        notify: ({bool dataChanged = true}) {},
      )..load();
      expect(settings.loadReliable, isTrue);
      for (final merge in [true, false]) {
        expect(settings.importBackup({'historyImages': 0}, merge: merge), 0);
        expect(settings.exportBackup(), isNot(contains('historyImages')));
      }
      expect(settings.loadReliable, isTrue);
    });

    test('compaction sees image tiles before fallback truncation', () async {
      final (store, _) = await boot(contextWindow: 5000);
      final chat = store.createChat('Ada', 'be kind');
      final client = _RecordingClient((_) => 'photo summary');
      protocolOverride = (_) => client;
      final image = File(p.join(dir.path, 'picture.png'));
      await image.writeAsBytes(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      ));
      for (var i = 0; i < 28; i++) {
        chat.msgs.add(Msg(
            id: 'p$i',
            out: true,
            text: '',
            time: i,
            kind: MsgKind.photo,
            data: {'path': image.path}));
      }
      final turns = await store.worldPreparedHistoryFor(chat);
      expect(store.compactionOf(chat.id)?.upToMessageId, 'p21');
      expect(turns.first.content.whereType<TextPart>().single.text,
          contains('photo summary'));
      expect(
          turns.expand((t) => t.content).whereType<ImagePart>(), hasLength(6));
    });

    test('large files retain their original bytes in both modes', () async {
      final (store, _) = await boot();
      final chat = store.createChat('Ada', 'be kind');
      for (var i = 0; i < 5; i++) {
        final f = File(p.join(dir.path, 'doc_$i.txt'));
        final content = 'FILE_${i}_START\n${'a' * 34950}\nFILE_${i}_END';
        await f.writeAsBytes(utf8.encode(content), flush: true);
        chat.msgs.add(Msg(
          id: 'file_$i',
          out: true,
          text: '',
          time: (i + 1) * 1000,
          kind: MsgKind.file,
          data: {
            'path': f.path,
            'name': 'doc_$i.txt',
            'size': content.length,
          },
        ));
      }

      // Companion mode (humanOn = true)
      final humanItems = conversationHistoryItems(
        chat.msgs,
        stickerMeaning: store.stickerMeaning,
        companion: true,
      );
      // Plain mode
      final plainItems = conversationHistoryItems(
        chat.msgs,
        stickerMeaning: store.stickerMeaning,
      );

      for (final items in [humanItems, plainItems]) {
        for (var i = 0; i < items.length; i++) {
          expect(items[i].content, contains('FILE_${i}_START'));
          expect(items[i].content, contains('FILE_${i}_END'));
        }
        final turns = assembleTurns(items, null);
        expect(needsCompaction(turns, 60000, 0.7), isTrue);
        final kept = truncateHistory(turns, 24000);
        expect(estimateRequestTokens(kept), lessThanOrEqualTo(21600));
        expect(kept.last.sourceId, 'file_4');
      }
    });
  });

  group('Compaction-synced distillation & daily first-open consolidation', () {
    test('one long multi-bubble reply counts as two turns for both gates',
        () async {
      final (store, _) = await boot();
      final chat = store.createChat('Ada', '');
      chat.msgs.add(Msg(id: 'q', out: true, text: 'hello', time: 1));
      for (var i = 0; i < 15; i++) {
        chat.msgs.add(Msg(id: 'a$i', out: false, text: 'x' * 120, time: i + 2));
      }
      expect(store.recallStore!.profile(chat.id).distilledThrough, isEmpty);
      expect(await store.distillRecall(chat), isFalse);
      final items =
          conversationHistoryItems(chat.msgs, stickerMeaning: (_) => '');
      expect(DailyConsolidator.isWorthCompacting(items), isFalse);
      chat.msgs.addAll([
        Msg(id: 'q2', out: true, text: 'more', time: 30),
        Msg(id: 'a2b', out: false, text: 'done', time: 31),
      ]);
      expect(store.recallStore!.profile(chat.id).distilledThrough, isEmpty);
    });

    test(
        'normal replies do not run background distillation or mutate system prefix',
        () async {
      final (store, _) = await boot(contextWindow: 128000);
      final chat = store.createChat('Ada', 'be kind');
      final systems = <String>[];
      final client = _RecordingClient((req) {
        if (req.system.contains('JSON')) {
          fail('distillation must not run during normal hot replies');
        }
        systems.add(req.system);
        return 'reply ${systems.length}';
      });
      protocolOverride = (_) => client;

      for (var i = 0; i < 4; i++) {
        store.addOut(chat, text: 'hello turn $i');
        expect(await store.humanReply(chat), isTrue);
      }
      // 8+ messages accumulated; still zero distillation calls and identical system.
      expect(systems, hasLength(4));
      expect(systems.toSet(), hasLength(1));
      expect(store.recallStore!.profile('global').core, isEmpty);
    });

    test('checkpoint commits before delayed automatic distillation finishes',
        () async {
      final (store, _) = await boot(contextWindow: 1800);
      store.setCompaction(store.compaction.copyWith(triggerRatio: 0.20));
      final chat = store.createChat('Ada', 'be kind');

      for (var i = 0; i < 10; i++) {
        chat.msgs.add(Msg(
          id: 'seed_$i',
          out: i.isEven,
          text: 'Longer conversation line $i ' * 15,
          time: (i + 1) * 1000,
        ));
      }
      store.addOut(chat, text: 'Latest question after long chat');

      final client = _GatedDistillationClient();
      protocolOverride = (_) => client;

      expect(await store.humanReply(chat).timeout(const Duration(seconds: 20)),
          isTrue);
      await client.distillationStarted.future
          .timeout(const Duration(seconds: 20));
      expect(client.compactCalls, 1);
      expect(store.compactionOf(chat.id)?.summary, contains('Earlier summary'));
      expect(store.recallStore!.profile(chat.id).distilledThrough, isEmpty);
      client.releaseDistillation.complete();
      await store.memoryGardener.idle(chat.id);
      expect(store.recallStore!.profile(chat.id).distilledThrough, isNotEmpty);
    });

    test(
        'daily first-open consolidation skips tiny deltas, runs once per day, and skips already compacted chats',
        () async {
      final (store, _) = await boot(contextWindow: 128000);
      store.setCompaction(
          store.compaction.copyWith(providerId: 't', modelId: 'test-model'));

      // Chat 1: tiny 2-message chat -> should be skipped completely.
      final tiny = store.createChat('Tiny', 'short chat');
      tiny.msgs.addAll([
        Msg(id: 't1', out: true, text: '早安', time: 1000),
        Msg(id: 't2', out: false, text: '早呀', time: 2000),
      ]);

      // Chat 2: substantial uncompacted chat -> should compact + distill.
      final rich = store.createChat('Rich', 'long chat');
      for (var i = 0; i < 16; i++) {
        rich.msgs.add(Msg(
          id: 'r$i',
          out: i.isEven,
          text: 'Yesterday detailed chat turn $i ' * 10,
          time: (i + 1) * 1000,
        ));
      }

      var compactCalls = 0;
      var distillCalls = 0;
      protocolOverride = (_) => _RecordingClient((req) {
            if (req.system.contains('summarize chat transcripts')) {
              compactCalls++;
              expect(req.params.reasoning, ReasoningEffort.off);
              return 'Daily summary of rich chat.';
            }
            if (req.system.contains('Update structured recall cards')) {
              distillCalls++;
              expect(req.params.reasoning, ReasoningEffort.off);
              return '{"atoms":[],"core":"Chatted yesterday","monologue":"Looking forward to today."}';
            }
            return 'unexpected';
          });

      final day1 = DateTime(2026, 12, 16, 8, 30).millisecondsSinceEpoch;
      final r1 = await store.runDailyConsolidation(nowMs: day1);
      expect(r1.ran, isTrue);
      expect(r1.compactedChats, 1);
      expect(compactCalls, 1);
      await store.memoryGardener.idle(rich.id);
      expect(distillCalls, 1);
      expect(store.compactionOf(tiny.id), isNull);
      expect(
          store.compactionOf(rich.id)?.summary, 'Daily summary of rich chat.');
      expect(store.recallStore!.profile(rich.id).monologue,
          'Looking forward to today.');

      // Re-opening later the same day is a complete no-op.
      final day1Later = DateTime(2026, 12, 16, 19, 0).millisecondsSinceEpoch;
      final r1Again = await store.runDailyConsolidation(nowMs: day1Later);
      expect(r1Again.ran, isFalse);
      expect(compactCalls, 1);
      expect(distillCalls, 1);

      // Opening on Day 2 with no new messages does NOT re-compact or re-distill.
      final day2 = DateTime(2026, 12, 17, 9, 0).millisecondsSinceEpoch;
      final r2 = await store.runDailyConsolidation(nowMs: day2);
      expect(r2.ran, isTrue);
      expect(r2.compactedChats, 0);
      expect(compactCalls, 1);
      expect(distillCalls, 1);
      expect(
        store.prefs.getString(DailyConsolidator.prefKey),
        '2026-12-17',
      );

      // Turning dailyEnabled off skips new-day consolidation unless forced.
      store.setCompaction(store.compaction.copyWith(dailyEnabled: false));
      final day3 = DateTime(2026, 12, 18, 9, 0).millisecondsSinceEpoch;
      final r3 = await store.runDailyConsolidation(nowMs: day3);
      expect(r3.ran, isFalse);
      expect(
        store.prefs.getString(DailyConsolidator.prefKey),
        '2026-12-17',
      );
    });

    test(
        'compaction/memory reasoning effort and persona modelReasoning are configurable',
        () async {
      final cpDefault = const CompactionSettings();
      expect(cpDefault.reasoning, ReasoningEffort.off);
      final cpLow = CompactionSettings.fromJson(
        cpDefault.copyWith(reasoning: ReasoningEffort.low).toJson(),
      );
      expect(cpLow.reasoning, ReasoningEffort.low);

      final (store, ai) = await boot(contextWindow: 128000);
      final entry = ai.settings.pool.first;
      store.setCompaction(store.compaction.copyWith(
          providerId: 't',
          modelId: 'test-model',
          reasoning: ReasoningEffort.low));
      final chat = store.createChat(
        'Bob',
        'p',
        modelProvider: entry.providerId,
        modelId: entry.modelId,
        modelReasoning: ReasoningEffort.high,
      );
      expect(chat.persona.modelReasoning, ReasoningEffort.high);
      expect(
        Persona.fromJson(chat.persona.toJson()).modelReasoning,
        ReasoningEffort.high,
      );

      ReasoningEffort? seenChatReasoning;
      ReasoningEffort? seenCompactReasoning;
      ReasoningEffort? seenDistillReasoning;
      protocolOverride = (_) => _RecordingClient((req) {
            if (req.system.contains('summarize chat transcripts')) {
              seenCompactReasoning = req.params.reasoning;
              return 'Summary with low reasoning.';
            }
            if (req.system.contains('Update structured recall cards')) {
              seenDistillReasoning = req.params.reasoning;
              return '{"atoms":[],"core":"Note","monologue":"Good."}';
            }
            seenChatReasoning = req.params.reasoning;
            return 'ok';
          });
      for (var i = 0; i < 16; i++) {
        chat.msgs.add(Msg(
          id: 'b$i',
          out: i.isEven,
          text: 'Conversation turn $i ' * 10,
          time: (i + 1) * 1000,
        ));
      }
      await store.humanReply(chat);
      expect(seenChatReasoning, ReasoningEffort.high);

      await store.runDailyConsolidation(
        nowMs: DateTime(2026, 12, 20, 9, 0).millisecondsSinceEpoch,
        force: true,
      );
      expect(seenCompactReasoning, ReasoningEffort.low);
      expect(seenDistillReasoning, ReasoningEffort.low);

      // Clearing persona modelReasoning back to null works via editPersona.
      store.editPersona(chat, 'Bob', 'p', modelReasoning: null);
      expect(chat.persona.modelReasoning, isNull);
    });
  });
}

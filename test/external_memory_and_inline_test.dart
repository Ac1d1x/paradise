import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/compaction_types.dart';
import 'package:paradise/data/ai/conversation_model.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/human/engine/memory_distiller.dart';
import 'package:paradise/data/human/memory.dart';
import 'package:paradise/data/human/tools/companion_schedule_tools.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/ai_fixture.dart';

class _FixedProtocol implements ProtocolClient {
  _FixedProtocol(this.reply);
  final String reply;

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    yield StreamChunk.text(reply);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('external_memory_test');
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    protocolOverride = null;
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  group('ExternalMemory', () {
    test('builds static prompt with global profile, role notes and monologue',
        () {
      final mem = ExternalMemory();
      mem.setGlobalProfile('- Prefers concise technical replies');
      mem.setRoleNote('c1', '- Met during a late-night debugging session');
      mem.setMonologue('c1', '有点担心她熬太晚，但又觉得她挺认真的。');

      final block = mem.buildStaticPrompt('c1');
      expect(block, contains('# Memory'));
      expect(block, contains('Prefers concise technical replies'));
      expect(block, contains('late-night debugging session'));
      expect(block, contains('有点担心她熬太晚'));

      final other = mem.buildStaticPrompt('c2');
      expect(other, contains('Prefers concise technical replies'));
      expect(other, isNot(contains('late-night debugging session')));
      expect(other, isNot(contains('有点担心她熬太晚')));
    });

    test('migrates legacy v1 item list into global and per-role notes', () {
      final mem = ExternalMemory();
      mem.importAny([
        {'content': 'User drinks iced americano', 'chatId': null},
        {'content': 'Calls persona XiaoQ', 'chatId': 'c1'},
        {'content': 'Dropped forgotten item', 'chatId': 'c1', 'forgotten': true},
      ], overwrite: true);
      expect(mem.globalProfile, contains('iced americano'));
      expect(mem.roleNoteOf('c1'), contains('XiaoQ'));
      expect(mem.roleNoteOf('c1'), isNot(contains('Dropped forgotten')));
    });
  });

  group('MemoryDistiller', () {
    test('distills transcript into profile, role memory and visible monologue',
        () async {
      protocolOverride = (_) => _FixedProtocol(
            '```json\n'
            '{"global_profile":"- 喜欢喝拿铁","role_memory":"- 一起修完了拟人引擎","inner_monologue":"看他把这一整块都理顺了，我其实挺替他开心的。"}\n'
            '```',
          );

      final store = await Store.load(dbPath: p.join(dir.path, 'paradise.db'));
      final ai = await AiConfig.load();
      seedTestAi(ai, providerId: 'p1', modelId: 'gpt-mini');
      store.attachAi(ai);

      final chat = store.createChat('小满', '温柔务实的搭档');
      store.addOut(chat, text: '我最喜欢喝拿铁');
      chat.msgs.add(Msg(id: 'in1', out: false, text: '记住啦，下次请你喝热拿铁', time: 2000));
      store.addOut(chat, text: '今天终于把拟人引擎理顺了');
      final last = Msg(id: 'in2', out: false, text: '辛苦啦，早点歇会', time: 4000);
      chat.msgs.add(last);

      final mem = store.human!.memory;
      final distiller = MemoryDistiller(nowMs: () => 5000);
      final res = await distiller.distill(
        chat: chat,
        memory: mem,
        aiConfig: ai,
        compaction: CompactionSettings(),
        fallbackModel: const ModelRef(providerId: 'p1', modelId: 'gpt-mini'),
        minNewMessages: 4,
      );

      expect(res.ok, isTrue);
      expect(res.updated, isTrue);
      expect(mem.globalProfile, contains('拿铁'));
      expect(mem.roleNoteOf(chat.id), contains('拟人引擎'));
      expect(mem.monologueOf(chat.id), contains('挺替他开心'));
      expect(mem.cursorOf(chat.id), last.id);
      expect(distiller.pendingMessages(chat, mem), isEmpty);
    });
  });

  group('parseRemindAt and remind tool', () {
    test('parses local datetime and clock-only rollover', () {
      final now = DateTime(2026, 12, 15, 20, 0).millisecondsSinceEpoch;
      expect(
        parseRemindAt('2026-12-16 08:30', now),
        DateTime(2026, 12, 16, 8, 30).millisecondsSinceEpoch,
      );
      expect(
        parseRemindAt('21:15', now),
        DateTime(2026, 12, 15, 21, 15).millisecondsSinceEpoch,
      );
      expect(
        parseRemindAt('08:30', now),
        DateTime(2026, 12, 16, 8, 30).millisecondsSinceEpoch,
      );
      expect(parseRemindAt('not-a-time', now), isNull);
    });

    test('sets and cancels reminder tasks cleanly', () async {
      final store = await Store.load(dbPath: p.join(dir.path, 'paradise.db'));
      final hub = store.human!..settings.proactive = true;
      final chat = store.createChat('小满', 'be kind');
      final now = DateTime(2026, 12, 15, 20, 0).millisecondsSinceEpoch;
      final tool =
          companionRemindTools(chat: chat, hub: hub, nowMs: () => now).single;

      final setOut = await tool.run({
        'action': 'set',
        'in_minutes': 30,
        'note': '喝水休息一下',
      });
      expect(setOut, contains('Reminder '));
      expect(hub.scheduler.open(chatId: chat.id), hasLength(1));
      final id = hub.scheduler.open(chatId: chat.id).single.id;

      final cancelOut = await tool.run({'action': 'cancel', 'id': id});
      expect(cancelOut, contains('Cancelled $id'));
      expect(hub.scheduler.open(chatId: chat.id), isEmpty);
    });
  });
}

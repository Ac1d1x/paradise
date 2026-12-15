import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/ai_fixture.dart';

/// End-to-end organic proactive check-in tests:
/// 1. Multi-bubble normal replies must NOT burn consecutiveProactive quota.
/// 2. Opted-in role fires once when nextCheckinAt is reached, increments
///    consecutiveProactive by 1 (not per split bubble), and respects cap.
/// 3. Disabling human.enabled or human.proactive stops all proactive ticks.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory device;
  late _CountingAdapter rec;

  setUp(() async {
    device = await Directory.systemTemp.createTemp('proactive_e2e_test');
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
    rec = _CountingAdapter();
    protocolOverride = (_) => rec;
  });

  tearDown(() async {
    protocolOverride = null;
    try {
      await device.delete(recursive: true);
    } catch (_) {}
  });

  Future<Store> boot() async {
    final s = await Store.load(dbPath: p.join(device.path, 'paradise.db'));
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'vision-model', contextWindow: 1000000, vision: true);
    s.attachAi(ai);
    s.human!.settings
      ..enabled = true
      ..proactive = true
      ..quiet = false
      ..replyDelayMs = 0
      ..pauseBaseMs = 10
      ..jitter = 0
      ..maxConsecutive = 2;
    return s;
  }

  test('normal multi-bubble reply does not block subsequent organic check-in',
      () async {
    final s = await boot();
    final now = DateTime.now().millisecondsSinceEpoch;
    final chat = s.createChat(
      'Her',
      'x',
      proactiveFreq: ProactiveFreq.frequent,
    );
    // Simulate a user message followed by a 4-bubble normal AI reply.
    chat.msgs.addAll([
      Msg(id: 'u1', out: true, text: 'hi', time: now - 120 * 60000),
      Msg(id: 'a1', out: false, text: 'hey', time: now - 119 * 60000),
      Msg(id: 'a2', out: false, text: 'how', time: now - 119 * 60000 + 1),
      Msg(id: 'a3', out: false, text: 'are', time: now - 119 * 60000 + 2),
      Msg(id: 'a4', out: false, text: 'you', time: now - 119 * 60000 + 3),
    ]);
    chat.touch();

    // First tick computes nextCheckinAt in the past (119m > max 90m) and fires!
    await s.humanTick();
    expect(rec.streams, 1,
        reason: '4 normal bubbles must not trigger consecutiveProactive cap');
    expect(chat.human.consecutiveProactive, 1,
        reason: 'one proactive turn increments cap by 1, even if split');

    // Immediate second tick must not fire again because nextCheckinAt reset.
    await s.humanTick();
    expect(rec.streams, 1);

    // Flushing persists the new proactive message cleanly to SQLite.
    await s.flush();
    final reloaded = await Store.load(dbPath: p.join(device.path, 'paradise.db'));
    expect(
      reloaded.chats.single.msgs.where((m) => m.proactive).isNotEmpty,
      isTrue,
    );
  });

  test('master switches strictly stop proactive ticks', () async {
    final s = await boot();
    final now = DateTime.now().millisecondsSinceEpoch;
    final chat = Chat(
      id: 'c1',
      persona: Persona(
        name: 'Her',
        prompt: 'x',
        color: 0,
        proactiveFreq: ProactiveFreq.frequent,
      ),
    );
    chat.msgs.add(Msg(id: 'u1', out: true, text: 'hi', time: now - 180 * 60000));
    s.chats.add(chat);

    s.human!.settings.enabled = false;
    await s.humanTick();
    expect(rec.streams, 0);

    s.human!.settings.enabled = true;
    s.human!.settings.proactive = false;
    await s.humanTick();
    expect(rec.streams, 0);
  });

  test('proactiveFreq.off never triggers organic check-ins', () async {
    final s = await boot();
    final now = DateTime.now().millisecondsSinceEpoch;
    final chat = Chat(
      id: 'c1',
      persona: Persona(
        name: 'ToolBot',
        prompt: 'x',
        color: 0,
        proactiveFreq: ProactiveFreq.off,
      ),
    );
    chat.msgs.add(Msg(id: 'u1', out: true, text: 'hi', time: now - 3 * 86400000));
    s.chats.add(chat);

    await s.humanTick();
    expect(rec.streams, 0);
  });
}

class _CountingAdapter implements ProtocolClient {
  var streams = 0;

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    streams++;
    yield const StreamChunk.text('line one\nline two\nline three');
  }
}

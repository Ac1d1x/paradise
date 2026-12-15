import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart' show TextPart;
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/ai_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory device;
  late _CountingAdapter adapter;

  setUp(() async {
    device = await Directory.systemTemp.createTemp('inbound_debounce_test');
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
    adapter = _CountingAdapter();
    protocolOverride = (_) => adapter;
  });

  tearDown(() async {
    protocolOverride = null;
    try {
      await device.delete(recursive: true);
    } catch (_) {}
  });

  Future<Store> boot() async {
    final store =
        await Store.load(dbPath: p.join(device.path, 'paradise.db'));
    final ai = await AiConfig.load();
    seedTestAi(ai, modelId: 'vision-model', contextWindow: 1000000, vision: true);
    store.attachAi(ai);
    return store;
  }

  test('rapid humanized sends become one model request', () async {
    final store = await boot();
    final chat = store.createChat('Her', 'x');
    store.human!.settings.inboundDebounceMs = 180;

    store.send(chat, 'first');
    store.send(chat, 'second');
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(adapter.streams, 0, reason: 'still inside the collection window');

    await adapter.done.future.timeout(const Duration(seconds: 5));
    var waited = 0;
    while (chat.msgs.where((m) => !m.out && !m.service).isEmpty &&
        waited < 3000) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      waited += 50;
    }
    expect(adapter.streams, 1);
    expect(chat.msgs.where((m) => m.out && !m.service), hasLength(2));
    expect(chat.msgs.where((m) => !m.out && !m.service), hasLength(1));
    final text = adapter.lastUserTexts.join('\n');
    expect(text, contains('first'));
    expect(text, contains('second'));
  });

  test('zero disables the wait and replies immediately', () async {
    final store = await boot();
    final chat = store.createChat('Her', 'x');
    store.human!.settings.inboundDebounceMs = 0;
    store.send(chat, 'hello');
    await adapter.done.future.timeout(const Duration(seconds: 5));
    expect(adapter.streams, 1);
  });
}

class _CountingAdapter implements ProtocolClient {
  final done = Completer<void>();
  var streams = 0;
  final lastUserTexts = <String>[];

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    streams++;
    lastUserTexts
      ..clear()
      ..addAll([
        for (final turn in req.messages)
          for (final part in turn.content)
            if (part is TextPart) part.text
      ]);
    yield const StreamChunk.text('ok');
    if (!done.isCompleted) done.complete();
  }
}

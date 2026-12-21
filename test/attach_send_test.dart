import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/protocols.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/ai_fixture.dart';

/// Reproduction: sending a photo together with a caption must reach the model
/// as one request and finish the run. A timeout here is the "sends then the
/// app hangs" report; the fake adapter captures exactly what the wire sees.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory device;
  final opened = <Store>[];

  late _RecorderAdapter rec;

  setUp(() async {
    device = await Directory.systemTemp.createTemp('attach_send_test');
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
    rec = _RecorderAdapter();
    protocolOverride = (_) => rec;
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
      await device.delete(recursive: true);
    } catch (_) {}
  });

  /// 1x1 red dot png
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  Future<Store> boot({bool blind = false}) async {
    final s = await Store.load(dbPath: p.join(device.path, 'paradise.db'));
    opened.add(s);
    final ai = await AiConfig.load();
    // the pool model must advertise what it can take or the history rebuild
    // (correctly) strips the bytes for a blind model
    seedTestAi(ai,
        modelId: 'vision-model',
        contextWindow: 1000000,
        vision: !blind,
        video: !blind);
    s.attachAi(ai);
    s.human!.settings
      ..replyDelayMs = 0
      ..pauseBaseMs = 0
      ..jitter = 0
      ..inboundDebounceMs = 0;
    return s;
  }

  ({Store store, Chat chat}) rig(Store s) {
    final chat = Chat(id: 'c1', persona: Persona(name: 'Her', prompt: 'x', color: 0));
    s.chats.add(chat);
    s.listenChat(chat);
    return (store: s, chat: chat);
  }

  Future<void> awaitAnswer(Store s, Chat chat, {int minCount = 1}) async {
    int answered() =>
        chat.msgs.where((m) => !m.out && !m.service && m.text.isNotEmpty).length;
    if (answered() >= minCount && !s.busy(chat)) return;
    final done = Completer<void>();
    void check() {
      if (!done.isCompleted && answered() >= minCount && !s.busy(chat)) {
        done.complete();
      }
    }

    s.addListener(check);
    chat.addListener(check);
    check();
    try {
      await done.future.timeout(const Duration(seconds: 5));
    } finally {
      s.removeListener(check);
      chat.removeListener(check);
    }
  }

  test('photo with caption reaches the model and the run finishes', () async {
    final s = await boot();
    final r = rig(s);
    final img = File(p.join(device.path, 'pic.png'))..writeAsBytesSync(png);

    s.sendBatch(r.chat, [
      (kind: MsgKind.photo, data: {'path': img.path, 'name': 'pic.png'}, text: 'look at this'),
    ]);

    await rec.done.future;
    expect(rec.error, isNull, reason: 'run failed: ${rec.error} ${rec.log.join(' | ')}');
    expect(rec.seenText.join(), contains('look at this'), reason: rec.log.join('\n'));
    expect(rec.imageParts, 1, reason: 'the model must receive the image');
    await awaitAnswer(s, r.chat);
    expect(r.chat.msgs.any((m) => !m.out && !m.service && m.text.isNotEmpty), isTrue, reason: 'an answer landed');
  });

  test('only video metadata and caption reach the model and the run finishes', () async {
    final s = await boot();
    final r = rig(s);
    final clip = File(p.join(device.path, 'clip.mp4'))..writeAsBytesSync(List<int>.filled(64 * 1024, 7));

    s.sendBatch(r.chat, [
      (kind: MsgKind.video, data: {'path': clip.path, 'name': 'clip.mp4', 'size': 64 * 1024, 'duration': 3}, text: 'watch this'),
    ]);

    await rec.done.future;
    await awaitAnswer(s, r.chat);
    expect(rec.error, isNull, reason: 'run failed: ${rec.error} ${rec.log.join(' | ')}');
    expect(rec.seenText.join(), contains('watch this'));
    expect(rec.seenText.join(), contains('clip.mp4'));
    expect(rec.imageParts, 0);
    expect(r.chat.msgs.any((m) => !m.out && !m.service && m.text.isNotEmpty), isTrue, reason: 'an answer landed');
  });

  test('photo without caption still works', () async {
    final s = await boot();
    final r = rig(s);
    final img = File(p.join(device.path, 'pic.png'))..writeAsBytesSync(png);

    s.sendBatch(r.chat, [
      (kind: MsgKind.photo, data: {'path': img.path, 'name': 'pic.png'}, text: ''),
    ]);

    await rec.done.future;
    expect(rec.error, isNull);
    expect(rec.imageParts, 1, reason: 'ran=${rec.streamRan} log=${rec.log.join(' | ')}');
  });

  test('a blind chain gets the placeholder text without the image bytes', () async {
    final s = await boot(blind: true);
    final r = rig(s);
    final img = File(p.join(device.path, 'pic.png'))..writeAsBytesSync(png);

    s.sendBatch(r.chat, [
      (kind: MsgKind.photo, data: {'path': img.path, 'name': 'pic.png'}, text: 'look at this'),
    ]);

    await rec.done.future;
    expect(rec.error, isNull);
    expect(rec.imageParts, 0, reason: 'a text-only chain must not receive image bytes');
    expect(rec.seenText.join(), contains('image is not visible to this model'));
    expect(rec.seenText.join(), contains('Do not infer or invent its contents'));
    expect(rec.seenText.join(), contains('look at this'));
  });

  // ── issue 19: the window goes up whole every turn, so what travels inside
  // it is the only thing the client gets to decide about

  File photo(String name) => File(p.join(device.path, name))..writeAsBytesSync(png);

  /// Waits for the nth request to reach the wire and for the bubble it
  /// produced to land, then waits until the run releases the chat so the next
  /// send is not swallowed by the one still in flight.
  Future<void> awaitTurn(int n, Store s, Chat chat) async {
    int answered() =>
        chat.msgs.where((m) => !m.out && !m.service && m.text.isNotEmpty).length;
    final target = answered() + 1;
    final done = Completer<void>();
    void check() {
      if (!done.isCompleted &&
          rec.requests.length >= n &&
          answered() >= target &&
          !s.busy(chat)) {
        done.complete();
      }
    }

    s.addListener(check);
    chat.addListener(check);
    check();
    try {
      await done.future.timeout(const Duration(seconds: 8));
    } finally {
      s.removeListener(check);
      chat.removeListener(check);
    }
    expect(rec.requests.length, greaterThanOrEqualTo(n),
        reason: 'request $n never ran: ${rec.log.join(' | ')}');
    expect(answered(), greaterThanOrEqualTo(target),
        reason: 'the reply to request $n never landed');
  }

  test('a photo batch keeps its bytes after an answer', () async {
    final s = await boot();
    final r = rig(s);

    s.sendBatch(r.chat, [
      for (var i = 1; i <= 4; i++) (kind: MsgKind.photo, data: {'path': photo('p$i.png').path, 'name': 'p$i.png'}, text: i == 1 ? 'four shots' : ''),
    ]);
    await awaitTurn(1, s, r.chat);
    expect(rec.requests[0].images.length, 4, reason: 'the pictures the user just sent are the question, not history');

    s.send(r.chat, 'now just words');
    await awaitTurn(2, s, r.chat);
    expect(rec.requests[1].images, rec.requests[0].images);
  });

  test('image stickers travel with photos, emoji and oversized images stay text only', () async {
    final s = await boot();
    final r = rig(s);
    final big = photo('big.png');
    await big.writeAsBytes(List.filled(5 * 1024 * 1024 + 1, 0));
    final path = photo('sticker.png').path;
    s.sendBatch(r.chat, [
      (kind: MsgKind.sticker, data: {'path': path}, text: ''),
      (kind: MsgKind.sticker, data: {'path': path, 'emoji': '🌊'}, text: ''),
      (kind: MsgKind.photo, data: {'path': big.path}, text: ''),
    ]);
    await awaitTurn(1, s, r.chat);
    expect(rec.requests.single.images.single.data, base64Encode(png));
  });

  test('a picture is read and encoded once, not once per reply', () async {
    final s = await boot();
    final r = rig(s);
    final img = photo('once.png');

    s.sendBatch(r.chat, [
      (kind: MsgKind.photo, data: {'path': img.path, 'name': 'once.png'}, text: 'what is this'),
    ]);
    await awaitTurn(1, s, r.chat);
    expect(rec.requests[0].images.length, 1);
    if (Platform.isWindows) {
      markTestSkipped('file modes do not gate reads on this platform');
      return;
    }
    // the proof that the second reply never opened the file: make it
    // unreadable and see that the picture still rides
    await Process.run('chmod', ['000', img.path]);
    try {
      await img.readAsBytes();
      markTestSkipped('this user can still read a mode 000 file, so the proof does not hold');
      return;
    } catch (_) {}

    s.send(r.chat, 'and again');
    await awaitTurn(2, s, r.chat);
    expect(rec.requests[1].images.map((e) => e.data), rec.requests[0].images.map((e) => e.data), reason: 'the encoding came back out of the cache');
    expect(rec.requests[1].images.length, 1);
  });

  test('the resolution of a sent picture rides along for the context estimate', () async {
    final s = await boot();
    final r = rig(s);

    s.sendBatch(r.chat, [
      (kind: MsgKind.photo, data: {'path': photo('size.png').path, 'name': 'size.png'}, text: 'what is this'),
    ]);
    await awaitTurn(1, s, r.chat);
    expect(rec.requests[0].images.first.width, 1, reason: 'the probe reads the png header');
    expect(rec.requests[0].images.first.height, 1);
  });

  // the report behind Settings > AI > Test compaction, which is the only place
  // the numbers a compaction produces are ever visible
  test('the compaction test reports what the summary bought', () async {
    final s = await boot();
    final r = rig(s);
    // written straight into the transcript: this is about the report, and
    // twenty real replies would only spend twenty paced seconds getting there
    // The message bodies alone must span two chunks even without labels.
    for (var i = 0; i < 20; i++) {
      s.addOut(r.chat, text: 'turn $i, and a good deal more talk than one line ${'padding' * 25}');
      r.chat.msgs.add(Msg(id: 'a$i', out: false, text: 'answer $i ${'padding' * 25}', time: i));
    }

    final report = await s.compactForTest(r.chat);
    expect(report.ok, isTrue, reason: 'compaction failed: ${report.error}');
    expect(report.afterTokens, lessThan(report.beforeTokens), reason: 'the point of the whole thing');
    expect(report.summary, 'ok', reason: 'the fake model answers with one word');
    expect(report.folded, 34, reason: 'everything but the six newest rows');
    expect(report.kept, 6, reason: 'the live thread stays verbatim');
    expect(report.targetChars, 1200);
    expect(report.model, 'vision-model');
    expect(rec.requests.length, 3, reason: 'the transcript is longer than one chunk, so it goes out twice and comes back through the merge prompt');
    expect(rec.requests.first.texts.single, contains('within 1200 characters'), reason: 'the budget reaches the model');
    expect(rec.requests.last.texts.single, contains('partial summaries'), reason: 'and the halves are merged by the other prompt');

    // Repeat the diagnostic against the same committed history.
    final again = await s.compactForTest(r.chat);
    expect(again.ok, isTrue);
    expect(again.beforeTokens, report.beforeTokens);
    expect(s.compactionOf(r.chat.id), isNull);
  });
}

class _RecorderAdapter implements ProtocolClient {
  final done = Completer<void>();
  final seenText = <String>[];
  final log = <String>[];

  /// One row per request: what it carried. Counting per request is the whole
  /// point of issue 19, a running total cannot show that a later reply carries
  /// less than an earlier one.
  final requests = <({List<String> texts, List<({String data, int? width, int? height})> images, List<String> videos})>[];
  var imageParts = 0;
  var streamRan = false;
  Object? error;

  @override
  Stream<StreamChunk> stream(ModelRequest req) async* {
    streamRan = true;
    final texts = <String>[];
    final images = <({String data, int? width, int? height})>[];
    final videos = <String>[];
    try {
      log.add('model=${req.modelId} turns=${req.messages.length} system=${req.system.length}');
      for (final t in req.messages) {
        log.add('turn ${t.role}: ${t.content.map((p) => p.runtimeType.toString()).join(',')}');
        for (final part in t.content) {
          switch (part) {
            case TextPart(:final text):
              texts.add(text);
              seenText.add(text);
            case ImagePart(:final data, :final pixelWidth, :final pixelHeight):
              images.add((data: data, width: pixelWidth, height: pixelHeight));
              imageParts++;
            default:
              break;
          }
        }
      }
      requests.add((texts: texts, images: images, videos: videos));
      yield const StreamChunk.text('ok');
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      if (!done.isCompleted) done.complete();
    }
  }
}

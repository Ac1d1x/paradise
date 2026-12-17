import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paradise/core/speech.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai/transport.dart';
import 'package:paradise/data/backup/backup_module.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/speech_config.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/bubble.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_paths.dart';

class _Output extends SpeechOutput {
  final spoken = <String>[];
  final paths = <String>[];
  int plays = 0;
  @override
  Future<void> prepareSystem(String voice, double speed) async {}
  @override
  Future<void> speak(String text) async => spoken.add(text);
  @override
  Future<void> prepareFile(String path) async => paths.add(path);
  @override
  Future<void> play() async {
    plays++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({'chats': '[]'}));
  tearDown(() => httpClientFactory = null);

  testWidgets('voice duration, external transcript control, and inline text',
      (t) async {
    final store = await Store.load();
    final chat = store.createChat('Ada', '');
    final message = store.humanSay(chat, '',
        kind: MsgKind.music,
        data: {'voice': true, 'text': '晚安啦', 'durationMs': 2600, 'path': ''});
    var requests = 0;
    httpClientFactory = () => MockClient((_) async {
          requests++;
          return http.Response('', 500);
        });
    store.speechConfig
      ..setEngine(TtsEngine.api)
      ..setBaseUrl('https://voice.example');
    await t.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: StoreScope(
          store: store,
          child: Scaffold(
              body: BubbleView(
                  msg: message,
                  chat: chat,
                  tail: true,
                  topNear: false,
                  maxWidth: 300))),
    ));
    await t.pumpAndSettle();
    expect(find.text('3"'), findsOneWidget);
    expect(find.text('晚安啦'), findsNothing);
    final pill = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is BubblePainter);
    final toggle = find.byKey(const ValueKey('voice-transcript-toggle'));
    expect(t.getSize(pill).height, lessThanOrEqualTo(40));
    expect(t.getRect(toggle).left, greaterThanOrEqualTo(t.getRect(pill).right));
    final collapsed = t.getSize(find.byType(BubbleView)).height;
    await t.tap(find.text('Transcribe'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 75));
    final midway = t.getSize(find.byType(BubbleView)).height;
    expect(midway, greaterThan(collapsed));
    await t.pumpAndSettle();
    expect(t.getSize(find.byType(BubbleView)).height, greaterThan(midway));
    expect(find.text('晚安啦'), findsOneWidget);
    expect(
        find.descendant(of: pill, matching: find.text('晚安啦')), findsOneWidget);
    await t.tap(find.text('Collapse'));
    await t.pumpAndSettle();
    expect(find.text('晚安啦'), findsNothing);
    expect(requests, 0);
    expect(message.data['path'], '');
    await store.shutdownForReplace();
  });

  testWidgets('outgoing voice keeps the transcript control beside the pill',
      (t) async {
    final store = await Store.load();
    final chat = store.createChat('Ada', '');
    final message = Msg(
      id: 'outgoing-voice',
      out: true,
      text: '',
      time: DateTime.now().millisecondsSinceEpoch,
      kind: MsgKind.music,
      data: {'voice': true, 'text': 'A long transcript', 'durationMs': 42000},
    );
    await t.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: StoreScope(
        store: store,
        child: Scaffold(
          body: BubbleView(
            msg: message,
            chat: chat,
            tail: true,
            topNear: false,
            maxWidth: 220,
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final pill = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is BubblePainter);
    final toggle = find.byKey(const ValueKey('voice-transcript-toggle'));
    expect(t.getRect(toggle).right, lessThanOrEqualTo(t.getRect(pill).left));
    expect(t.getRect(pill).width + t.getRect(toggle).width,
        lessThanOrEqualTo(220));
    expect(t.takeException(), isNull);
    await store.shutdownForReplace();
  });

  group('playback', () {
    late Store store;
    late Chat chat;
    late Msg message;
    late SpeechConfig config;
    late _Output output;
    late SpeechService service;
    late Directory docs;
    setUp(() async {
      docs = await useTempDocsDir('speech');
      store = await Store.load();
      store.debugBackupDocsDir = docs;
      chat = store.createChat('Ada', '', ttsVoice: 'coral');
      message = store.humanSay(chat, '',
          kind: MsgKind.music,
          data: {'voice': true, 'text': 'Goodnight', 'path': ''});
      output = _Output();
      service = SpeechService(output);
      config = store.speechConfig
        ..setBaseUrl('https://voice.example')
        ..setEngine(TtsEngine.api);
    });
    tearDown(() async {
      await store.shutdownForReplace();
      await docs.delete(recursive: true);
    });
    Future<void> tap() => service.toggle(chat, message, config, null);
    test('stop and replay share a single request and archive the result',
        () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var requests = 0;
      httpClientFactory = () => MockClient((req) async {
            requests++;
            expect(req.url.path, '/audio/speech');
            expect(jsonDecode(req.body)['voice'], 'coral');
            if (!entered.isCompleted) entered.complete();
            await release.future;
            return http.Response.bytes([1, 2, 3], 200);
          });
      final first = tap();
      await entered.future.timeout(const Duration(seconds: 3));
      expect(service.playback.value?.loading, isTrue);
      await tap();
      expect(service.playback.value, isNull);
      final replay = tap();
      release.complete();
      await Future.wait([first, replay]);
      await tap();
      expect(requests, 1);
      expect(output.plays, 2);
      final path = message.data['path'] as String;
      expect(output.paths, [path, path]);
      expect(await File(path).readAsBytes(), [1, 2, 3]);
      final bytes = await store.exportBackupArchive();
      final archive = parseJsonBackupArchive(bytes);
      expect(archive.assets, hasLength(1));
      expect(archive.missing, isEmpty);
      store.deleteChat(chat);
      await File(path).delete();
      final report = await store.importBackupArchive(bytes, overwrite: true);
      expect(report.warnings, isEmpty);
      final restored = store.chats.singleWhere((item) => item.id == chat.id);
      final voice = restored.msgs.single;
      expect(voice.voiceText, 'Goodnight');
      await service.toggle(restored, voice, config, null);
      expect(requests, 1);
      expect(output.plays, 3);
      expect(await File(output.paths.last).readAsBytes(), [1, 2, 3]);
    });
    test('failed synthesis can be retried and a missing file regenerated',
        () async {
      var requests = 0;
      httpClientFactory = () => MockClient((_) async => ++requests == 1
          ? http.Response('failed', 500)
          : http.Response.bytes([4], 200));
      await expectLater(tap(), throwsA(anything));
      expect(message.data['path'], '');
      expect(service.playback.value, isNull);
      await tap();
      await File(message.data['path'] as String).delete();
      await tap();
      expect(output.plays, 2);
      expect(requests, 3);
    });
    test('late audio after chat deletion is discarded', () async {
      httpClientFactory = () => MockClient((_) async {
            store.deleteChat(chat);
            return http.Response.bytes([1, 2], 200);
          });
      await service.autoPlay(chat, [message],
          config..setAutoSpeak(AutoSpeak.voiceOnly), null, () => true);
      expect(output.plays, 0);
      expect(message.data['path'], '');
      expect(docs.listSync(recursive: true).whereType<File>(), isEmpty);
    });
    test('device reads in order only in the foreground chat and requested mode',
        () async {
      config.setEngine(TtsEngine.system);
      final text = store.humanSay(chat, 'Hello');
      Future<void> read() => service.autoPlay(chat, [text, message], config,
          null, () => store.humanMode.isViewing(chat));
      store.openId = chat.id;
      await read();
      expect(output.spoken, isEmpty);
      config.setAutoSpeak(AutoSpeak.voiceOnly);
      await read();
      expect(output.spoken, ['Goodnight']);
      config.setAutoSpeak(AutoSpeak.all);
      await read();
      store.openId = 'other';
      await read();
      store.openId = chat.id;
      store.setForeground(false);
      await read();
      expect(output.spoken, ['Goodnight', 'Hello', 'Goodnight']);
      expect(message.data['path'], '');
    });
  });
}

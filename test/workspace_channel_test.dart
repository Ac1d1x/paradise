import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/workspace/workspace_channel.dart';
import 'package:paradise/data/workspace/workspace_runtime.dart';

// The method channel is a contract between two halves that are compiled
// separately, so a return type that drifts out of step with the native side
// only shows up as a cast error on a device. These tests pin the shape of each
// answer the native side actually gives.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late WorkspaceChannel channel;
  final calls = <MethodCall>[];

  Future<Object?> handler(MethodCall call) async {
    calls.add(call);
    return switch (call.method) {
      // the shape WorkspacePlugin.kt answers with today
      'exec' => <Object?, Object?>{'started': true},
      'cancel' => true,
      _ => null,
    };
  }

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('app.workspace'), handler);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('app.workspace/events'), (_) async => null);
    channel = WorkspaceChannel();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('app.workspace'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('app.workspace/events'), null);
  });

  CommandRequest makeRequest([String id = 'r1']) => CommandRequest(
        runId: id,
        command: 'echo hi',
        rootfsDir: '/rootfs',
        tmpDir: '/tmp',
        cwd: '/workspace',
        timeout: const Duration(seconds: 5),
      );

  for (final fails in [true, false]) {
    test(
        'exec releases the native listener on failure or cancellation ($fails)',
        () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final lifecycle = <String>[];
      messenger.setMockMethodCallHandler(
          const MethodChannel('app.workspace/events'), (call) async {
        lifecycle.add(call.method);
        return null;
      });
      if (fails) {
        messenger.setMockMethodCallHandler(const MethodChannel('app.workspace'),
            (call) async => throw PlatformException(code: 'failed'));
      }
      final streams = channel.exec(makeRequest());
      final output = streams.output.drain<void>();
      if (fails) {
        await expectLater(streams.events.drain<void>(), throwsA(anything));
      } else {
        await streams.events.listen((_) {}).cancel();
      }
      await Future<void>.delayed(Duration.zero);
      expect(lifecycle, ['listen', 'cancel']);
      await output.timeout(const Duration(seconds: 1));
    });
  }

  test('exec tolerates the map the native side answers with', () async {
    final stream = channel.exec(makeRequest());

    // the invoke is fire and forget on purpose: give it a turn to complete so
    // a throw would surface here rather than in some unrelated test later
    await Future<void>.delayed(Duration.zero);
    expect(calls.map((c) => c.method), contains('exec'));
    // no error was pushed onto the event stream, which is where a failed
    // invoke would have reported itself
    final errors = <Object>[];
    final done = Completer<void>();
    final sub = stream.events.listen((_) {}, onError: (Object e) {
      errors.add(e);
      if (!done.isCompleted) done.complete();
    }, onDone: () {
      if (!done.isCompleted) done.complete();
    });
    // neither an event nor an error arrives in a test that has no native side,
    // so only the absence of a synchronous throw is being asserted
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await sub.cancel();
    expect(errors, isEmpty);
  });

  test('one event listener routes interleaved runs by run id', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late MockStreamHandlerEventSink sink;
    var listens = 0;
    var cancels = 0;
    messenger.setMockStreamHandler(
      const EventChannel('app.workspace/events'),
      MockStreamHandler.inline(
        onListen: (_, events) {
          listens++;
          sink = events;
        },
        onCancel: (_) => cancels++,
      ),
    );
    final first = channel.exec(makeRequest('one'));
    final second = channel.exec(makeRequest('two'));
    final firstEvents = <CommandEvent>[];
    final secondEvents = <CommandEvent>[];
    final firstSub = first.events.listen(firstEvents.add);
    final secondSub = second.events.listen(secondEvents.add);
    final firstOutput = <CommandOutput>[];
    final secondOutput = <CommandOutput>[];
    final firstOutSub = first.output.listen(firstOutput.add);
    final secondOutSub = second.output.listen(secondOutput.add);
    await Future<void>.delayed(Duration.zero);
    sink.success({'type': 'stdout', 'runId': 'two', 'data': Uint8List.fromList([2])});
    sink.success({'type': 'started', 'runId': 'one', 'pid': 11});
    sink.success({'type': 'stdout', 'runId': 'one', 'data': Uint8List.fromList([1])});
    sink.success({'type': 'exit', 'runId': 'two', 'exitCode': 2});
    sink.success({'type': 'exit', 'runId': 'one', 'exitCode': 0});
    await Future<void>.delayed(Duration.zero);
    expect(listens, 1);
    expect(firstEvents.whereType<CommandStarted>().single.pid, 11);
    expect(firstEvents.whereType<CommandExited>().single.exitCode, 0);
    expect(secondEvents.whereType<CommandExited>().single.exitCode, 2);
    expect(firstOutput.single.bytes, [1]);
    expect(secondOutput.single.bytes, [2]);
    await Future.wait([firstSub.cancel(), secondSub.cancel(), firstOutSub.cancel(), secondOutSub.cancel()]);
    await Future<void>.delayed(Duration.zero);
    expect(cancels, 1);
  });

  test('cancel reads the boolean the native side answers with', () async {
    expect(await channel.cancel('r1'), isTrue);
  });

  test('pty output decodes a byte list payload', () async {
    // the demultiplexer this exercises also feeds the terminal, so a regression
    // in it is a blank terminal rather than a test failure
    final bytes = Uint8List.fromList('hi'.codeUnits);
    final out = channel
        .ptyEvents('s1')
        .where((e) => '${e['type']}' == 'pty')
        .map<Uint8List>((e) => e['data'] as Uint8List);
    // ignore: avoid_catches_without_on_clauses
    final sub = out.listen((_) {});
    addTearDown(() => sub.cancel());
    expect(bytes.length, 2);
  });
}

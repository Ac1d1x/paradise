import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/recall/embedding/embedder.dart';

void _fakeEmbeddingWorker(SendPort main) {
  final commands = ReceivePort();
  main.send(commands.sendPort);
  commands.listen((message) {
    final request = message as Map<Object?, Object?>;
    final reply = request['reply']! as SendPort;
    final method = request['method']! as String;
    final id = request['id']! as int;
    final value = request['value'];
    final text = method == 'embed' && value is Map
        ? value['text']! as String
        : value?.toString() ?? '';
    reply.send({
      'id': id,
      'value': method == 'embed'
          ? <double>[text.length.toDouble(), 1]
          : null,
    });
    if (method == 'stop') commands.close();
  });
}

void _exitingWorker(SendPort main) {
  final commands = ReceivePort();
  main.send(commands.sendPort);
  commands.listen((_) => commands.close());
}

void main() {
  test('unexpected exit fails the pending load', () async {
    await expectLater(NativeEmbedder.startWithWorkerForTesting('test', _exitingWorker), throwsStateError);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  test('handshake and multiple responses use one ReceivePort subscription',
      () async {
    final embedder = await NativeEmbedder.startWithWorkerForTesting(
      'test-model.gguf',
      _fakeEmbeddingWorker,
    );

    expect(await embedder.embed('semantic query'), [14, 1]);
    expect(await embedder.embed('a'), [1, 1]);

    await embedder.unload();
  });
}

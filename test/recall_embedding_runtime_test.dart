import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/recall/embedding/embedder.dart';

void main() {
  test('idle unload drains the model and the next query reloads it', () async {
    final workers = <_Worker>[];
    RecallEmbeddingRuntime.configureForTesting(
      loader: () async {
        final worker = _Worker();
        workers.add(worker);
        return worker;
      },
      idleTimeout: const Duration(milliseconds: 20),
    );

    await RecallEmbeddingRuntime.embedQuery('first query');
    expect(RecallEmbeddingRuntime.isLoaded, isTrue);
    await RecallEmbeddingRuntime.embed('first query');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(RecallEmbeddingRuntime.isLoaded, isFalse);
    expect(workers.single.unloads, 1);

    await RecallEmbeddingRuntime.embedQuery('second query');
    expect(RecallEmbeddingRuntime.isLoaded, isTrue);
    expect(workers, hasLength(2));
    await RecallEmbeddingRuntime.unload();
    expect(workers.last.unloads, 1);
  });
}

class _Worker implements Embedder {
  bool _alive = true;
  int unloads = 0;

  @override
  bool get alive => _alive;

  @override
  Future<List<double>> embed(String text,
          {int maxTokens = 512,
          Duration timeout = const Duration(seconds: 15)}) async =>
      List.filled(512, 0);

  @override
  Future<List<List<double>>> embedBatch(List<String> texts,
          {int maxTokens = 512,
          Duration timeout = const Duration(seconds: 30)}) async =>
      [for (final _ in texts) List.filled(512, 0)];

  @override
  Future<void> unload() async {
    unloads++;
    _alive = false;
  }
}

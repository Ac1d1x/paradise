import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:sqflite/sqflite.dart';

import 'embedding/embedder.dart'
    show RecallEmbeddingRuntime, RecallModelInstaller;
import 'embedding/native_vector_index.dart';
import 'recall_fts.dart';
import 'recall_models.dart';
import 'recall_scorer.dart';
import 'recall_store.dart';
import 'recall_vector_store.dart';

/// Timing samples reduced the same way everywhere: median plus mean.
typedef BenchStats = ({double median, double mean});

BenchStats _stats(List<double> samples) {
  if (samples.isEmpty) return (median: 0, mean: 0);
  final sorted = [...samples]..sort();
  final mid = sorted.length ~/ 2;
  final median = sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
  final mean = samples.fold(0.0, (a, b) => a + b) / samples.length;
  return (median: median, mean: mean);
}

/// Structured result of one [RecallBenchmark.run5000] pass. Every duration is
/// in milliseconds; vector quality numbers are percentages / absolute cosine
/// deltas. Native-model sections stay null when the bundled model is absent.
class RecallBenchmarkReport {
  const RecallBenchmarkReport({
    required this.count,
    required this.queryRounds,
    required this.backend,
    required this.writeMs,
    required this.lexicalFullScanMs,
    required this.lexicalFtsMs,
    required this.vectorLoadValidMs,
    required this.vectorExactMs,
    required this.vectorResidentMs,
    required this.recallAt4Percent,
    required this.top4MaxCosineError,
    this.embedQueryHotMs,
    this.batchSerialMs,
    this.batchParallelMs,
    this.nativeError,
  });

  final int count;
  final int queryRounds;

  /// 'NativeRecallVectorIndex' on Android with the NEON kernels present,
  /// 'DartRecallVectorIndex' on the pure-Dart fallback.
  final String backend;

  /// Total wall time to write [count] atoms + FTS5 rows + 512-d vectors.
  final double writeMs;

  final BenchStats lexicalFullScanMs;
  final BenchStats lexicalFtsMs;
  final BenchStats vectorLoadValidMs;
  final BenchStats vectorExactMs;
  final BenchStats vectorResidentMs;

  /// Mean top-4 id overlap between the old full scan and the resident two
  /// stage search, over all rounds, in percent.
  final double recallAt4Percent;

  /// Largest absolute cosine difference on shared top-4 ids, old vs resident.
  final double top4MaxCosineError;

  final BenchStats? embedQueryHotMs;
  final BenchStats? batchSerialMs;
  final BenchStats? batchParallelMs;
  final String? nativeError;

  double get lexicalSpeedup =>
      lexicalFtsMs.mean > 0 ? lexicalFullScanMs.mean / lexicalFtsMs.mean : 0;
  double get vectorOldSpeedup =>
      vectorResidentMs.mean > 0
          ? vectorLoadValidMs.mean / vectorResidentMs.mean
          : 0;
  double get vectorExactSpeedup =>
      vectorResidentMs.mean > 0
          ? vectorExactMs.mean / vectorResidentMs.mean
          : 0;
  double get batchSpeedup =>
      batchParallelMs != null && batchParallelMs!.mean > 0
          ? batchSerialMs!.mean / batchParallelMs!.mean
          : 0;

  double get batchThroughputPerSec =>
      batchParallelMs == null || batchParallelMs!.mean <= 0
          ? 0
          : 8 * 1000 / batchParallelMs!.mean;

  String _ms(BenchStats s) =>
      'median ${s.median.toStringAsFixed(2)} ms / mean ${s.mean.toStringAsFixed(2)} ms';

  String _msOr(String label, BenchStats? s) =>
      s == null ? '$label: skipped' : '$label: ${_ms(s)}';

  /// Human readable multi-line summary; every line also went through
  /// `print('[RECALL_BENCH] ...')` while the run was in flight.
  String formatSummary() {
    final b = StringBuffer()
      ..writeln('RecallBenchmark · $count atoms · $queryRounds rounds · '
          'index: $backend')
      ..writeln('写入+FTS5建索引: ${writeMs.toStringAsFixed(1)} ms')
      ..writeln('词法 旧版全表扫描: ${_ms(lexicalFullScanMs)}')
      ..writeln('词法 FTS5候选+精排: ${_ms(lexicalFtsMs)} · '
          '加速 ${lexicalSpeedup.toStringAsFixed(1)}×')
      ..writeln('向量 旧版loadValid全表: ${_ms(vectorLoadValidMs)}')
      ..writeln('向量 纯Float32常驻精确: ${_ms(vectorExactMs)} · '
          '加速 ${vectorExactSpeedup.toStringAsFixed(1)}×')
      ..writeln('向量 Int8粗排+F32精排: ${_ms(vectorResidentMs)} · '
          '加速 ${vectorOldSpeedup.toStringAsFixed(1)}×')
      ..writeln('Recall@4 重合率: ${recallAt4Percent.toStringAsFixed(1)}% · '
          'Top-4最大余弦误差: ${top4MaxCosineError.toStringAsFixed(5)}');
    if (embedQueryHotMs != null) {
      b..writeln('端侧推理 单句热态: ${_ms(embedQueryHotMs!)}')
        ..writeln(_msOr('批量 8条串行', batchSerialMs))
        ..writeln(_msOr('批量 8条单次', batchParallelMs));
      if (batchParallelMs != null) {
        b.writeln('批量加速 ${batchSpeedup.toStringAsFixed(1)}× · '
            '吞吐 ${batchThroughputPerSec.toStringAsFixed(1)} 条/秒');
      }
    } else {
      b.writeln('端侧推理: ${nativeError ?? '模型未就绪，跳过'}');
    }
    return b.toString().trim();
  }
}

/// Fully isolated benchmark engine for the recall warehouse.
///
/// Everything happens inside a throwaway SQLite database in the system
/// temporary directory: the caller's paradise.db is never opened, so a run can
/// never touch real user memories. The temp directory is closed and deleted in
/// a finally block.
abstract final class RecallBenchmark {
  static const _scope = 'bench';
  static const _modelTag = 'recall-benchmark';
  static const _topics = [
    '饮茶', '旅行', '工作', '音乐', '运动', '饮食', '电影', '阅读',
  ];

  /// Builds [count] synthetic bilingual cards with evolution timelines and
  /// triggers inside an isolated temp database, then measures the write path,
  /// the lexical search paths, the three vector search paths and — when the
  /// bundled on-device model is installed — real inference latency. Progress
  /// and results are logged as `[RECALL_BENCH] key=value` lines so an adb
  /// logcat capture of a Release build carries the whole dataset.
  static Future<RecallBenchmarkReport> run5000({
    int count = 5000,
    int queryRounds = 20,
  }) async {
    final dir = await Directory.systemTemp.createTemp('recall_bench');
    Database? db;
    try {
      final dbPath =
          '${dir.path}${Platform.pathSeparator}recall_bench.db';
      db = await openDatabase(dbPath, version: 1, onCreate: (raw, _) async {
        await RecallStore.create(raw);
        await RecallVectorStore.create(raw);
      });
      final report = await _run(db, count: count, queryRounds: queryRounds);
     debugPrint('[RECALL_BENCH] ===== report begin =====');
      for (final line in report.formatSummary().split('\n')) {
       debugPrint('[RECALL_BENCH] $line');
      }
     debugPrint('[RECALL_BENCH] ===== report end =====');
      return report;
    } finally {
      try {
        await db?.close();
      } catch (_) {}
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  static Future<RecallBenchmarkReport> _run(
    Database db, {
    required int count,
    required int queryRounds,
  }) async {
   debugPrint('[RECALL_BENCH] config count=$count queryRounds=$queryRounds');
    final rng = math.Random(20241227);
    final atoms = _atoms(count);
    final vectors = _vectors(atoms, rng);

    // ---------------------------------------------------------- write path
    final writeWatch = Stopwatch()..start();
    await db.transaction((txn) async {
      for (final atom in atoms) {
        await RecallStore.writeAtom(txn, atom);
        await RecallFts.upsert(txn, atom);
      }
    });
    final vecStore = RecallVectorStore(db);
    const batch = 256;
    for (var start = 0; start < atoms.length; start += batch) {
      final end = math.min(start + batch, atoms.length);
      await vecStore.saveBatch(
        [
          for (var i = start; i < end; i++)
            (atom: atoms[i], vector: vectors[atoms[i].id]!),
        ],
        modelTag: _modelTag,
        nowMs: 1,
      );
    }
    writeWatch.stop();
   debugPrint('[RECALL_BENCH] write_ms=${writeWatch.elapsedMicroseconds / 1000}');

    // ------------------------------------------------------ lexical search
    final scorer = const RecallScorer();
    final fts = RecallFts(db);
    final ftsOk = await fts.supported();
   debugPrint('[RECALL_BENCH] fts5_available=$ftsOk');
    final lexicalOld = <double>[];
    final lexicalNew = <double>[];
    for (var round = 0; round < queryRounds; round++) {
      final query = _lexicalQuery(round, count);
      final watch = Stopwatch()..start();
      scorer.rank(query, atoms,
          limit: 4, minScore: 0, triggerBoost: 3);
      watch.stop();
      lexicalOld.add(watch.elapsedMicroseconds / 1000);
      final watch2 = Stopwatch()..start();
      final ids = ftsOk
          ? await fts.searchCandidateIds(db,
              scopes: {_scope}, query: query, limit: 128)
          : null;
      final candidates = ids == null
          ? atoms
          : [for (final atom in atoms) if (ids.contains(atom.id)) atom];
      scorer.rank(query, candidates,
          limit: 4, minScore: 0, triggerBoost: 3);
      watch2.stop();
      lexicalNew.add(watch2.elapsedMicroseconds / 1000);
    }

    // ------------------------------------------------------- vector search
    const dim = 512;
    final queryVectors = [
      for (var round = 0; round < queryRounds; round++)
        _queryVector(round, rng),
    ];
    // One untimed resident warm-up builds the arena so rounds measure the hot
    // path, not the one-off load.
    await vecStore.searchResidentTopK(queryVectors.first,
        modelTag: _modelTag,
        dimension: dim,
        scopes: {_scope},
        coarseK: 64,
        topK: 4);
    final exactIndex = openRecallVectorIndex(dimension: dim);
    try {
      final baseline = await vecStore.loadValid(
          modelTag: _modelTag, dimension: dim, scopes: {_scope});
      for (final row in baseline) {
        exactIndex.upsert(row.atomId, _scope, row.vector);
      }
      final oldSamples = <double>[];
      final exactSamples = <double>[];
      final residentSamples = <double>[];
      var overlap = 0;
      var maxError = 0.0;
      for (final query in queryVectors) {
        // Old path: drag every blob out of SQLite, re-verify SHA-256, score
        // in Dart.
        final watch = Stopwatch()..start();
        final rows = await vecStore.loadValid(
            modelTag: _modelTag, dimension: dim, scopes: {_scope});
        final scored = <(String, double)>[];
        for (final row in rows) {
          var dot = 0.0;
          final vector = row.vector;
          for (var i = 0; i < dim; i++) {
            dot += vector[i] * query[i];
          }
          scored.add((row.atomId, dot));
        }
        scored.sort((a, b) => b.$2.compareTo(a.$2));
        final oldTop = scored.take(4).toList();
        watch.stop();
        oldSamples.add(watch.elapsedMicroseconds / 1000);

        final watch2 = Stopwatch()..start();
        exactIndex.searchExactF32(query,
            scopes: {_scope}, topK: 4, minCosine: -2.0);
        watch2.stop();
        exactSamples.add(watch2.elapsedMicroseconds / 1000);

        final watch3 = Stopwatch()..start();
        final resident = await vecStore.searchResidentTopK(query,
            modelTag: _modelTag,
            dimension: dim,
            scopes: {_scope},
            coarseK: 64,
            topK: 4);
        watch3.stop();
        residentSamples.add(watch3.elapsedMicroseconds / 1000);

        final oldScores = {for (final row in oldTop) row.$1: row.$2};
        overlap += resident
            .where((hit) => oldScores.containsKey(hit.atomId))
            .length;
        for (final hit in resident) {
          final reference = oldScores[hit.atomId];
          if (reference != null) {
            maxError = math.max(maxError, (reference - hit.cosine).abs());
          }
        }
      }
      final recallAt4 = 100 * overlap / (queryRounds * 4);
     debugPrint('[RECALL_BENCH] recall_at4_percent=${recallAt4.toStringAsFixed(2)} '
          'top4_max_cosine_error=${maxError.toStringAsFixed(6)}');

      // ------------------------------------------------- native inference
      final native = await _nativeBenchmark();
      return RecallBenchmarkReport(
        count: count,
        queryRounds: queryRounds,
        backend: exactIndex.runtimeType.toString(),
        writeMs: writeWatch.elapsedMicroseconds / 1000,
        lexicalFullScanMs: _stats(lexicalOld),
        lexicalFtsMs: _stats(lexicalNew),
        vectorLoadValidMs: _stats(oldSamples),
        vectorExactMs: _stats(exactSamples),
        vectorResidentMs: _stats(residentSamples),
        recallAt4Percent: recallAt4,
        top4MaxCosineError: maxError,
        embedQueryHotMs: native?.query,
        batchSerialMs: native?.serial,
        batchParallelMs: native?.parallel,
        nativeError: native?.error,
      );
    } finally {
      exactIndex.dispose();
    }
  }

  static List<RecallAtom> _atoms(int count) {
    final base = DateTime(2026, 1, 1).millisecondsSinceEpoch;
    return [
      for (var i = 0; i < count; i++)
        () {
          final topic = _topics[i % _topics.length];
          final text = i == 0
              ? '我最喜欢茉莉花茶，每天清晨都喝一杯。\n演进：初尝龙井 → 偏好转向茉莉花茶 → '
                  '固定晨饮习惯。\nJasmine tea every morning, no sugar.'
              : '记忆卡$i：关于$topic的偏好 preference $i，user likes $topic style $i。\n'
                  '演进：初见$topic → 熟悉$topic细节 → 稳定习惯$i。\n'
                  'timeline $i: noted on day ${i % 30}, mood ${(i % 7) + 1}';
          final triggers = i == 0
              ? const ['茉莉花茶', 'jasmine', '晨饮']
              : ['$topic$i', 'kw$i'];
          return RecallAtom(
            id: 'bench-$i',
            scope: _scope,
            kind: RecallKind.values[i % RecallKind.values.length],
            text: text,
            triggers: triggers,
            createdAt: base + i,
            updatedAt: base + i,
          );
        }(),
    ];
  }

  static Map<String, List<double>> _vectors(
      List<RecallAtom> atoms, math.Random rng) {
    const dim = 512;
    final centers = [
      for (var c = 0; c < _topics.length; c++)
        List<double>.generate(dim, (_) => rng.nextDouble() * 2 - 1),
    ];
    final out = <String, List<double>>{};
    for (var i = 0; i < atoms.length; i++) {
      final center = centers[i % centers.length];
      // Card 0 is the injected high-relevance target: hugging its cluster
      // center far tighter than any other member.
      final noise = i == 0 ? 0.02 : 0.35;
      final mixed = [
        for (var d = 0; d < dim; d++)
          center[d] + (rng.nextDouble() * 2 - 1) * noise,
      ];
      out[atoms[i].id] = _normalize(mixed);
    }
    return out;
  }

  static List<double> _queryVector(int round, math.Random rng) {
    const dim = 512;
    // Deterministic per-round center pick, small noise: the exact and the
    // resident search must both resolve the same dominant neighborhood.
    final seed = List<double>.generate(
        dim, (d) => math.sin((round * 131 + d * 17) % 977) );
    return _normalize([
      for (var d = 0; d < dim; d++) seed[d] + (rng.nextDouble() - 0.5) * 0.05,
    ]);
  }

  static List<double> _normalize(List<double> vector) {
    var norm = 0.0;
    for (final value in vector) {
      norm += value * value;
    }
    norm = math.sqrt(math.max(norm, 1e-12));
    return [for (final value in vector) value / norm];
  }

  static String _lexicalQuery(int round, int count) {
    final topic = _topics[round % _topics.length];
    return '$topic preference kw${(round * 97) % count} 茉莉花茶 jasmine tea';
  }

  /// Real on-device inference timings. Skipped (null) whenever the bundled
  /// model is not installed — desktop tests and lexical-only installs must
  /// still get full storage/search numbers without a model.
  static Future<_NativeBench?> _nativeBenchmark() async {
    try {
      if (!await RecallModelInstaller.isBundled) return null;
      final loadStarted = Stopwatch()..start();
      await RecallEmbeddingRuntime.ensureLoaded();
     debugPrint('[RECALL_BENCH] model_load_ms=${loadStarted.elapsedMilliseconds}');
      final text = '我更喜欢无糖豆浆，也会使用 Android 手机。I prefer unsweetened soy milk.';
      // Warm-up, then hot rounds.
      await RecallEmbeddingRuntime.embed(text, maxTokens: 256);
      final querySamples = <double>[];
      for (var i = 0; i < 5; i++) {
        final watch = Stopwatch()..start();
        await RecallEmbeddingRuntime.embed(text, maxTokens: 256);
        watch.stop();
        querySamples.add(watch.elapsedMicroseconds / 1000);
      }
      const texts = [
        '茉莉花茶偏爱，清晨饮用，不加糖。',
        'Jasmine tea preference in the morning.',
        '周末徒步与城市骑行的时间线记录。',
        'Weekend hiking and city cycling timeline.',
        '工作日通勤地铁线路与换乘习惯。',
        'Commute subway line and transfer habits.',
        '音乐收藏：爵士钢琴与粤语老歌。',
        'Music library: jazz piano and Cantopop classics.',
      ];
      final serialVecs = <List<double>>[];
      final serialWatch = Stopwatch()..start();
      for (var i = 0; i < texts.length; i++) {
        serialVecs
            .add(await RecallEmbeddingRuntime.embed(texts[i], maxTokens: 256));
      }
      serialWatch.stop();
      final serialSamples = [serialWatch.elapsedMicroseconds / 1000];
      final watch = Stopwatch()..start();
      final batched = await RecallEmbeddingRuntime.embedBatch(texts,
          maxTokens: 256);
      watch.stop();
      final parallelSamples = [watch.elapsedMicroseconds / 1000];
      var minCosine = 1.0;
      for (var i = 0; i < serialVecs.length && i < batched.length; i++) {
        var dot = 0.0;
        for (var d = 0; d < serialVecs[i].length; d++) {
          dot += serialVecs[i][d] * batched[i][d];
        }
        if (dot < minCosine) minCosine = dot;
      }
      debugPrint(
          '[RECALL_BENCH] batch_output_count=${batched.length} '
          'batch_min_cosine=${minCosine.toStringAsFixed(6)}');
      return _NativeBench(
        query: _stats(querySamples),
        serial: _stats(serialSamples),
        parallel: _stats(parallelSamples),
      );
    } catch (error) {
     debugPrint('[RECALL_BENCH] native_inference_error=$error');
      return _NativeBench(error: error.toString());
    }
  }
}

class _NativeBench {
  const _NativeBench({this.query, this.serial, this.parallel, this.error});
  final BenchStats? query;
  final BenchStats? serial;
  final BenchStats? parallel;
  final String? error;
}

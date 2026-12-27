import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/recall/recall_benchmark.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The benchmark engine must run end to end on a throwaway database without
/// touching real user data, and the resident two-stage search must agree with
/// the exhaustive baseline it replaces.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('RecallBenchmark.run5000 full pipeline at reduced scale', () async {
    final report = await RecallBenchmark.run5000(count: 200, queryRounds: 5);
    expect(report.count, 200);
    expect(report.queryRounds, 5);
    expect(report.writeMs, greaterThan(0));
    expect(report.lexicalFullScanMs.mean, greaterThan(0));
    expect(report.lexicalFtsMs.mean, greaterThan(0));
    expect(report.vectorLoadValidMs.mean, greaterThan(0));
    expect(report.vectorExactMs.mean, greaterThan(0));
    expect(report.vectorResidentMs.mean, greaterThan(0));
    // The injected target card dominates its cluster, so both the old and the
    // new search must resolve the same top-4 neighborhood almost always.
    expect(report.recallAt4Percent, greaterThanOrEqualTo(99));
    expect(report.top4MaxCosineError, lessThan(0.01));
    // The summary prints every metric the logcat capture relies on.
    expect(report.formatSummary(), contains('Recall@4'));
    expect(report.formatSummary(), contains('加速'));
    // The native model is not installed in the test sandbox; the report must
    // degrade to a skipped section instead of failing.
    expect(report.embedQueryHotMs, isNull);
  });
}

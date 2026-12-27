import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _SearchNative = Int32 Function(Pointer<Void>, Pointer<Float>, Int32,
    Pointer<Int32>, Int32, Int32, Int32, Float, Pointer<Int64>, Pointer<Float>);
typedef _SearchDart = int Function(Pointer<Void>, Pointer<Float>, int,
    Pointer<Int32>, int, int, int, double, Pointer<Int64>, Pointer<Float>);

/// A resident recall vector index with two ranking stages: an exhaustive
/// per-vector symmetric-Int8 coarse pass over every vector inside the allowed
/// scopes (top [coarseK] slots survive), followed by an exact Float32 cosine
/// rerank of just those candidates. Nothing between the stages prunes by
/// topic, centroid or cluster - recall is bounded only by quantization noise.
abstract class RecallVectorIndex {
  int upsert(String atomId, String scope, List<double> vector);
  int remove(String atomId);
  void clear();
  List<({String atomId, double cosine})> searchTopK(
    List<double> query, {
    required Set<String> scopes,
    int coarseK = 64,
    int topK = 8,
    double minCosine = -2.0,
  });
  List<({String atomId, double cosine})> searchExactF32(
    List<double> query, {
    required Set<String> scopes,
    int topK = 8,
    double minCosine = -2.0,
  });
  int get size;
  void dispose();
}

/// FFI bindings for libbass_recall.so. Falls back to [DartRecallVectorIndex]
/// off Android or whenever the native symbols cannot be resolved, so desktop,
/// tests and CI keep exercising the same algorithm in pure Dart.
class NativeRecallVectorIndex implements RecallVectorIndex {
  NativeRecallVectorIndex._(this._lib, this._dim) {
    _create = _lib
        .lookupFunction<Pointer<Void> Function(Int32), Pointer<Void> Function(int)>(
            'bass_recall_index_create');
    _destroy = _lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('bass_recall_index_destroy');
    _clear = _lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('bass_recall_index_clear');
    _upsert = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Int64, Int32, Pointer<Float>, Int32),
        int Function(
            Pointer<Void>, int, int, Pointer<Float>, int)>('bass_recall_index_upsert');
    _remove = _lib.lookupFunction<Int32 Function(Pointer<Void>, Int64),
        int Function(Pointer<Void>, int)>('bass_recall_index_remove');
    _size = _lib.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('bass_recall_index_size');
    _search = _searchFn('bass_recall_index_search');
    _searchExact = _searchFn('bass_recall_index_search_exact_f32');
    _handle = _create(_dim);
    if (_handle == nullptr) throw StateError('bass_recall_index_create failed');
  }

  /// Opens the native index; returns null when unavailable (non-Android
  /// platforms, missing or older libraries without the symbols).
  static RecallVectorIndex? open({int dimension = 512}) {
    if (!Platform.isAndroid) return null;
    try {
      final lib = DynamicLibrary.open('libbass_recall.so');
      // Probing one symbol also proves the whole set exists in this build.
      lib.lookup('bass_recall_index_search_exact_f32');
      return NativeRecallVectorIndex._(lib, dimension);
    } catch (_) {
      return null;
    }
  }

  _SearchDart _searchFn(String name) =>
      _lib.lookupFunction<_SearchNative, _SearchDart>(name);

  final DynamicLibrary _lib;
  final int _dim;
  late final Pointer<Void> Function(int) _create;
  late final void Function(Pointer<Void>) _destroy;
  late final void Function(Pointer<Void>) _clear;
  late final int Function(Pointer<Void>, int, int, Pointer<Float>, int) _upsert;
  late final int Function(Pointer<Void>, int) _remove;
  late final int Function(Pointer<Void>) _size;
  late final _SearchDart _search;
  late final _SearchDart _searchExact;
  late Pointer<Void> _handle;

  final _keyToAtom = HashMap<int, String>();
  final _atomToKey = HashMap<String, int>();
  final _scopeToId = HashMap<String, int>();
  var _nextKey = 1;
  var _nextScope = 1;

  int _scopeId(String scope) =>
      _scopeToId.putIfAbsent(scope, () => _nextScope++);

  @override
  int upsert(String atomId, String scope, List<double> vector) {
    if (vector.length != _dim) return -1;
    final key = _atomToKey[atomId] ?? _nextKey++;
    _keyToAtom[key] = atomId;
    _atomToKey[atomId] = key;
    final native = calloc<Float>(_dim);
    for (var i = 0; i < _dim; i++) {
      native[i] = vector[i];
    }
    final rc = _upsert(_handle, key, _scopeId(scope), native, _dim);
    calloc.free(native);
    return rc;
  }

  @override
  int remove(String atomId) {
    final key = _atomToKey.remove(atomId);
    if (key == null) return -1;
    _keyToAtom.remove(key);
    return _remove(_handle, key);
  }

  @override
  void clear() {
    _clear(_handle);
    _keyToAtom.clear();
    _atomToKey.clear();
  }

  List<({String atomId, double cosine})> _run(
    _SearchDart fn,
    List<double> query, {
    required Set<String> scopes,
    required int coarseK,
    required int topK,
    required double minCosine,
  }) {
    if (query.length != _dim || scopes.isEmpty || topK <= 0) return const [];
    final scopeIds = calloc<Int32>(scopes.length);
    var s = 0;
    for (final scope in scopes) {
      scopeIds[s++] = _scopeToId[scope] ?? _scopeId(scope);
    }
    final q = calloc<Float>(_dim);
    for (var i = 0; i < _dim; i++) {
      q[i] = query[i];
    }
    final keys = calloc<Int64>(topK);
    final scores = calloc<Float>(topK);
    try {
      final count = fn(_handle, q, _dim, scopeIds, scopes.length, coarseK,
          topK, minCosine, keys, scores);
      if (count < 0) return const [];
      return [
        for (var i = 0; i < count; i++)
          (
            atomId: _keyToAtom[keys[i]] ?? '',
            cosine: scores[i].toDouble(),
          ),
      ];
    } finally {
      calloc.free(scopeIds);
      calloc.free(q);
      calloc.free(keys);
      calloc.free(scores);
    }
  }

  @override
  List<({String atomId, double cosine})> searchTopK(List<double> query,
          {required Set<String> scopes,
          int coarseK = 64,
          int topK = 8,
          double minCosine = -2.0}) =>
      _run(_search, query,
          scopes: scopes, coarseK: coarseK, topK: topK, minCosine: minCosine);

  @override
  List<({String atomId, double cosine})> searchExactF32(List<double> query,
          {required Set<String> scopes, int topK = 8, double minCosine = -2.0}) =>
      _run(_searchExact, query,
          scopes: scopes, coarseK: 0, topK: topK, minCosine: minCosine);

  @override
  int get size => _size(_handle);

  @override
  void dispose() {
    final handle = _handle;
    if (handle == nullptr) return;
    _handle = nullptr;
    _destroy(handle);
    _keyToAtom.clear();
    _atomToKey.clear();
  }
}

/// Pure-Dart twin of the native index: the same dense Int8/Float32 slots,
/// per-vector symmetric quantization, coarse Top-K heap and Float32 rerank,
/// so desktop, CI and devices without libbass_recall.so keep working.
class DartRecallVectorIndex implements RecallVectorIndex {
  DartRecallVectorIndex({int dimension = 512}) : dim = dimension;

  final int dim;
  final _rows = <_Row>[];
  final _atomToKey = HashMap<String, int>();
  final _keyToRow = HashMap<int, int>();
  var _nextKey = 1;

  @override
  int get size => _rows.length;

  @override
  int upsert(String atomId, String scope, List<double> vector) {
    if (vector.length != dim) return -1;
    final quantized = Int8List(dim);
    final scale = _quantize(vector, quantized);
    if (scale == null) return -2;
    var norm = 0.0;
    for (var i = 0; i < dim; i++) {
      norm += vector[i] * vector[i];
    }
    norm = math.sqrt(norm);
    final invNorm = norm > 0 ? 1.0 / norm : 0.0;
    final key = _atomToKey[atomId] ?? _nextKey++;
    _atomToKey[atomId] = key;
    final existing = _keyToRow[key];
    if (existing != null) {
      final row = _rows[existing];
      row
        ..scope = scope
        ..scale = scale
        ..invNorm = invNorm
        ..f32.setAll(0, vector)
        ..i8.setAll(0, quantized);
      return 0;
    }
    _keyToRow[key] = _rows.length;
    _rows.add(_Row(
      key: key,
      atomId: atomId,
      scope: scope,
      scale: scale,
      invNorm: invNorm,
      f32: Float32List.fromList(vector),
      i8: quantized,
    ));
    return 0;
  }

  @override
  int remove(String atomId) {
    final key = _atomToKey.remove(atomId);
    if (key == null) return -1;
    final index = _keyToRow.remove(key);
    if (index == null) return -1;
    final last = _rows.removeLast();
    if (index != _rows.length) {
      // swap-and-pop, same O(1) shape as the native side.
      _rows[index] = last;
      _keyToRow[last.key] = index;
    }
    return 0;
  }

  @override
  void clear() {
    _rows.clear();
    _keyToRow.clear();
    _atomToKey.clear();
  }

  List<({String atomId, double cosine})> _rank(
    List<double> query, {
    required Set<String> scopes,
    required bool exact,
    required int coarseK,
    required int topK,
    required double minCosine,
  }) {
    if (query.length != dim || scopes.isEmpty || topK <= 0) return const [];
    final q8 = Int8List(dim);
    final qScale = _quantize(query, q8);
    if (qScale == null) return const [];
    var qNorm = 0.0;
    for (var i = 0; i < dim; i++) {
      qNorm += query[i] * query[i];
    }
    qNorm = math.sqrt(qNorm);
    final invQNorm = qNorm > 0 ? 1.0 / qNorm : 0.0;

    // Stage 1: exhaustive coarse pass over EVERY row inside the scopes. The
    // min-heap keeps the coarseK best approximate cosines alive.
    final heap = <int>[]; // row indices, min-heap on approximate score.
    final heapScore = <double>[];
    void heapPush(int row, double score) {
      heap.add(row);
      heapScore.add(score);
      var child = heap.length - 1;
      while (child > 0) {
        final parent = (child - 1) >> 1;
        if (heapScore[parent] <= heapScore[child]) break;
        heap.swap(parent, child);
        heapScore.swap(parent, child);
        child = parent;
      }
    }

    void heapPop() {
      // Move the last element to the root and sift it down.
      if (heap.length == 1) {
        heap.removeLast();
        heapScore.removeLast();
        return;
      }
      heap[0] = heap.removeLast();
      heapScore[0] = heapScore.removeLast();
      var parent = 0;
      while (true) {
        final left = parent * 2 + 1;
        final right = left + 1;
        var smallest = parent;
        if (left < heap.length && heapScore[left] < heapScore[smallest]) {
          smallest = left;
        }
        if (right < heap.length && heapScore[right] < heapScore[smallest]) {
          smallest = right;
        }
        if (smallest == parent) break;
        heap.swap(parent, smallest);
        heapScore.swap(parent, smallest);
        parent = smallest;
      }
    }

    final coarse = <int>[];
    for (var slot = 0; slot < _rows.length; slot++) {
      final row = _rows[slot];
      if (!scopes.contains(row.scope)) continue;
      if (exact) {
        coarse.add(slot);
        continue;
      }
      var dot = 0;
      final i8 = row.i8;
      for (var i = 0; i < dim; i++) {
        dot += i8[i] * q8[i];
      }
      final approx = dot * qScale * row.scale * row.invNorm;
      if (coarseK <= 0) {
        coarse.add(slot);
        continue;
      }
      if (heap.length < coarseK) {
        heapPush(slot, approx);
      } else if (approx > heapScore[0]) {
        heapPop();
        heapPush(slot, approx);
      }
    }
    coarse.addAll(heap);

    // Stage 2: exact Float32 cosine over the surviving candidates only.
    final hits = <({String atomId, double cosine})>[];
    for (final slot in coarse) {
      final row = _rows[slot];
      var dot = 0.0;
      final f32 = row.f32;
      for (var i = 0; i < dim; i++) {
        dot += f32[i] * query[i];
      }
      final cosine = dot * row.invNorm * invQNorm;
      if (cosine >= minCosine) hits.add((atomId: row.atomId, cosine: cosine));
    }
    hits.sort((a, b) {
      final byScore = b.cosine.compareTo(a.cosine);
      return byScore != 0 ? byScore : a.atomId.compareTo(b.atomId);
    });
    return hits.take(topK).toList(growable: false);
  }

  @override
  List<({String atomId, double cosine})> searchTopK(List<double> query,
          {required Set<String> scopes,
          int coarseK = 64,
          int topK = 8,
          double minCosine = -2.0}) =>
      _rank(query,
          scopes: scopes,
          exact: false,
          coarseK: coarseK,
          topK: topK,
          minCosine: minCosine);

  @override
  List<({String atomId, double cosine})> searchExactF32(List<double> query,
          {required Set<String> scopes, int topK = 8, double minCosine = -2.0}) =>
      _rank(query,
          scopes: scopes, exact: true, coarseK: 0, topK: topK, minCosine: minCosine);

  /// Per-vector symmetric quantization, matching the C++ kernel.
  static double? _quantize(List<double> vector, Int8List out) {
    var maxAbs = 0.0;
    for (final value in vector) {
      if (!value.isFinite) return null;
      maxAbs = math.max(maxAbs, value.abs());
    }
    final scale = maxAbs > 0 ? maxAbs / 127.0 : 1.0;
    for (var i = 0; i < vector.length; i++) {
      out[i] = (vector[i] / scale).round().clamp(-127, 127);
    }
    return scale;
  }

  @override
  void dispose() => clear();
}

class _Row {
  _Row({
    required this.key,
    required this.atomId,
    required this.scope,
    required this.scale,
    required this.invNorm,
    required this.f32,
    required this.i8,
  });
  final int key;
  final String atomId;
  String scope;
  double scale;
  double invNorm;
  final Float32List f32;
  final Int8List i8;
}

/// Chooses the resident index implementation: native on Android with the
/// symbols present, the same-algorithm Dart twin everywhere else.
RecallVectorIndex openRecallVectorIndex({int dimension = 512}) =>
    NativeRecallVectorIndex.open(dimension: dimension) ??
    DartRecallVectorIndex(dimension: dimension);

extension _Swap<T> on List<T> {
  void swap(int a, int b) {
    final tmp = this[a];
    this[a] = this[b];
    this[b] = tmp;
  }
}

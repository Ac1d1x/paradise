import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'recall_models.dart';

typedef VerifiedVector = ({
  String atomId,
  int version,
  String hash,
  List<double> vector
});
typedef VectorInput = ({RecallAtom atom, List<double> vector});

/// Derived embeddings live beside recall data but are excluded from snapshots.
class RecallVectorStore {
  RecallVectorStore(this._db);

  final Database _db;
  // Each open DB owns a separate bounded cache.
  final _cache = <(String, int, String, int, String, int), Float32List>{};
  int generation = 0;

  void invalidate() {
    generation++;
    _verified.clear();
    _cache.clear();
  }

  static Future<void> create(DatabaseExecutor db) => db.execute('''
    CREATE TABLE recall_vectors (
      atom_id TEXT NOT NULL REFERENCES recall_atoms(id) ON DELETE CASCADE,
      model_tag TEXT NOT NULL, atom_version INTEGER NOT NULL,
      content_hash TEXT NOT NULL, dim INTEGER NOT NULL CHECK (dim > 0),
      vec BLOB NOT NULL, updated_at INTEGER NOT NULL,
      PRIMARY KEY (atom_id, model_tag)
    )
  ''');

  static String contentHash(RecallAtom atom) =>
      _hashValues(atom.scope, atom.kind.name, atom.text, atom.triggers);

  static String _hashValues(
          String scope, String kind, String text, List<String> triggers) =>
      sha256
          .convert(utf8.encode(jsonEncode([scope, kind, text, triggers])))
          .toString();

  Future<bool> save({
    required RecallAtom atom,
    required String modelTag,
    required List<double> vector,
    required int nowMs,
    bool Function()? generationIsCurrent,
  }) async =>
      (await saveBatch([(atom: atom, vector: vector)],
          modelTag: modelTag,
          nowMs: nowMs,
          generationIsCurrent: generationIsCurrent)) ==
      1;

  Future<int> saveBatch(List<VectorInput> inputs,
      {required String modelTag,
      required int nowMs,
      bool Function()? generationIsCurrent}) async {
    final saved = await _db.transaction((txn) async {
      var count = 0;
      for (final item in inputs) {
        if (generationIsCurrent != null && !generationIsCurrent()) break;
        try {
          if (await _save(txn, item.atom, item.vector, modelTag, nowMs,
              generationIsCurrent)) {
            count++;
          }
        } on DatabaseException {
          if (inputs.length == 1) rethrow;
        }
      }
      return count;
    });
    if (saved > 0) _cache.clear();
    return saved;
  }

  Future<bool> _save(Transaction txn, RecallAtom atom, List<double> vector,
      String modelTag, int nowMs, bool Function()? generationIsCurrent) async {
    if (vector.isEmpty || vector.any((value) => !value.isFinite)) return false;
    final hash = contentHash(atom);
    final data = ByteData(vector.length * 4);
    for (var i = 0; i < vector.length; i++) {
      data.setFloat32(i * 4, vector[i], Endian.little);
      if (!data.getFloat32(i * 4, Endian.little).isFinite) return false;
    }
    if (generationIsCurrent != null && !generationIsCurrent()) return false;
    final rows = await txn.query('recall_atoms',
        columns: ['scope', 'kind', 'text', 'triggers', 'version', 'always_on'],
        where: 'id = ?',
        whereArgs: [atom.id]);
    if (rows.isEmpty) return false;
    final row = rows.single;
    if (row['scope'] != atom.scope ||
        row['kind'] != atom.kind.name ||
        row['text'] != atom.text ||
        row['triggers'] != jsonEncode(atom.triggers) ||
        row['always_on'] == 1 ||
        row['version'] != atom.version) {
      return false;
    }
    if (generationIsCurrent != null && !generationIsCurrent()) return false;
    await txn.insert(
        'recall_vectors',
        {
          'atom_id': atom.id,
          'model_tag': modelTag,
          'atom_version': atom.version,
          'content_hash': hash,
          'dim': vector.length,
          'vec': data.buffer.asUint8List(),
          'updated_at': nowMs,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
    return true;
  }

  Future<List<VerifiedVector>> loadValid({
    Set<String>? scopes,
    required String modelTag,
    required int dimension,
  }) async {
    if (scopes != null && scopes.isEmpty) return [];
    final filter = scopes == null
        ? ''
        : 'AND a.scope IN (${List.filled(scopes.length, "?").join(",")})';
    final epoch = generation;
    final rows = await _db.rawQuery('''
      SELECT v.atom_id, v.vec, v.content_hash, a.scope, a.kind, a.text, a.triggers, a.version
      FROM recall_vectors v
      JOIN recall_atoms a ON a.id = v.atom_id
      WHERE v.model_tag = ? AND v.dim = ? AND v.atom_version = a.version
        AND a.always_on = 0 $filter
    ''', [modelTag, dimension, ...?scopes]);
    final result = <VerifiedVector>[];
    if (epoch != generation) return result;
    for (final row in rows) {
      try {
        final blob = row['vec'] as Uint8List;
        if (blob.lengthInBytes != dimension * 4) continue;
        final triggers =
            (jsonDecode(row['triggers'] as String) as List).cast<String>();
        final hash = _hashValues(row['scope']! as String,
            row['kind']! as String, row['text']! as String, triggers);
        if (hash != row['content_hash']) continue;
        final id = row['atom_id'] as String;
        final version = row['version'] as int;
        final key = (id, version, modelTag, dimension, hash, epoch);
        final cached = _cache.remove(key);
        final values =
            cached != null && _sameBytes(cached, blob) ? cached : _decode(blob);
        if (values == null) {
          _verified.clear();
          continue;
        }
        _cache[key] = values;
        if (_cache.length > 4096) _cache.remove(_cache.keys.first);
        result.add((atomId: id, version: version, hash: hash, vector: values));
      } catch (_) {
        // Corrupt derived data is ignored and can be rebuilt.
      }
    }
    return result;
  }

  static bool _sameBytes(Float32List cached, Uint8List blob) {
    if (Endian.host != Endian.little) return false;
    final bytes = Uint8List.view(
        cached.buffer, cached.offsetInBytes, cached.lengthInBytes);
    for (var i = 0; i < blob.length; i++) {
      if (bytes[i] != blob[i]) return false;
    }
    return true;
  }

  static Float32List? _decode(Uint8List blob) {
    final Float32List values;
    if (blob.offsetInBytes % 4 == 0 && Endian.host == Endian.little) {
      values = Float32List.sublistView(blob);
    } else {
      final data = ByteData.sublistView(blob);
      values = Float32List(blob.length ~/ 4);
      for (var i = 0; i < values.length; i++) {
        values[i] = data.getFloat32(i * 4, Endian.little);
      }
    }
    return values.every((v) => v.isFinite) ? values.asUnmodifiableView() : null;
  }

  // Check new or replaced rows once, then scan just metadata on later passes.
  final _verified = <(int, String, int, String, int, String)>{};
  (int, int)? _revision;
  Future<Set<String>> indexedIds(String tag, int dimension) async {
    // Same-connection updates and external commits can both replace a blob
    // without changing the id, rowid, or content hash.
    final local = Sqflite.firstIntValue(await _db.rawQuery('SELECT total_changes()')) ?? 0;
    final external = Sqflite.firstIntValue(await _db.rawQuery('PRAGMA data_version')) ?? 0;
    if (_revision != (local, external)) _verified.clear();
    _revision = (local, external);
    final rows = await _db.rawQuery('''
      SELECT v.rowid AS rid,v.atom_id,v.content_hash,a.scope,a.kind,a.text,a.triggers,a.version
      FROM recall_vectors v JOIN recall_atoms a ON a.id=v.atom_id
      WHERE v.model_tag=? AND v.dim=? AND length(v.vec)=?
        AND a.version=v.atom_version AND a.always_on=0
    ''', [tag, dimension, dimension * 4]);
    final ids = <String>{};
    final missing = <int, (int, String, int, String, int, String)>{};
    for (final row in rows) {
      try {
        final triggers =
            (jsonDecode(row['triggers'] as String) as List).cast<String>();
        final hash = _hashValues(row['scope'] as String, row['kind'] as String,
            row['text'] as String, triggers);
        if (hash != row['content_hash']) continue;
        final key = (
          row['rid'] as int,
          row['atom_id'] as String,
          row['version'] as int,
          tag,
          dimension,
          hash
        );
        if (_verified.contains(key)) {
          ids.add(key.$2);
        } else {
          missing[key.$1] = key;
        }
      } catch (_) {
        // Invalid metadata will be rebuilt.
      }
    }
    final pending = missing.keys.toList();
    for (var start = 0; start < pending.length; start += 128) {
      final batch = pending.skip(start).take(128).toList();
      final marks = List.filled(batch.length, '?').join(',');
      final blobs = await _db.rawQuery(
          'SELECT rowid AS rid,vec FROM recall_vectors WHERE rowid IN ($marks)',
          batch);
      for (final row in blobs) {
        final key = missing[row['rid']]!;
        final bytes = row['vec'];
        if (bytes is! Uint8List ||
            bytes.length != dimension * 4 ||
            _decode(bytes) == null) {
          continue;
        }
        ids.add(key.$2);
        _verified.add(key);
        if (_verified.length > 16384) _verified.remove(_verified.first);
      }
    }
    return ids;
  }

  Future<void> removeModel(String modelTag) async {
    invalidate();
    await _db.delete('recall_vectors',
        where: 'model_tag = ?', whereArgs: [modelTag]);
  }

  Future<void> clearModel(String modelTag) => removeModel(modelTag);

  Future<({int indexed, int eligible})> coverage({
    required Iterable<RecallAtom> atoms,
    required String modelTag,
    required int dimension,
  }) async {
    final eligible = atoms.where((atom) => !atom.alwaysOn).toList();
    final valid = await indexedIds(modelTag, dimension);
    final ids = eligible.map((atom) => atom.id).toSet();
    return (indexed: valid.intersection(ids).length, eligible: eligible.length);
  }
}

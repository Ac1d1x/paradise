import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'recall_models.dart';

/// Derived embeddings live beside recall data but are excluded from snapshots.
class RecallVectorStore {
  RecallVectorStore(this._db);

  final Database _db;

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
  }) async {
    if (vector.isEmpty || vector.any((value) => !value.isFinite)) return false;
    final hash = contentHash(atom);
    final data = ByteData(vector.length * 4);
    for (var i = 0; i < vector.length; i++) {
      data.setFloat32(i * 4, vector[i], Endian.little);
    }
    return _db.transaction((txn) async {
      if (generationIsCurrent != null && !generationIsCurrent()) return false;
      final rows = await txn.query('recall_atoms',
          columns: [
            'scope',
            'kind',
            'text',
            'triggers',
            'version',
            'always_on'
          ],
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
    });
  }

  Future<List<({String atomId, List<double> vector})>> loadValid({
    required String modelTag,
    required int dimension,
  }) async {
    final rows = await _db.rawQuery('''
      SELECT v.atom_id, v.vec, v.content_hash, a.scope, a.kind, a.text, a.triggers
      FROM recall_vectors v
      JOIN recall_atoms a ON a.id = v.atom_id
      WHERE v.model_tag = ? AND v.dim = ? AND v.atom_version = a.version
        AND a.always_on = 0
    ''', [modelTag, dimension]);
    final result = <({String atomId, List<double> vector})>[];
    for (final row in rows) {
      try {
        final blob = row['vec'] as Uint8List;
        if (blob.lengthInBytes != dimension * 4) continue;
        final triggers =
            (jsonDecode(row['triggers'] as String) as List).cast<String>();
        final hash = _hashValues(row['scope']! as String,
            row['kind']! as String, row['text']! as String, triggers);
        if (hash != row['content_hash']) continue;
        final data = ByteData.sublistView(blob);
        final values = List<double>.generate(
            dimension, (i) => data.getFloat32(i * 4, Endian.little));
        if (values.every((value) => value.isFinite)) {
          result.add((atomId: row['atom_id'] as String, vector: values));
        }
      } catch (_) {
        // Corrupt derived data is ignored and can be rebuilt.
      }
    }
    return result;
  }

  Future<void> removeModel(String modelTag) => _db
      .delete('recall_vectors', where: 'model_tag = ?', whereArgs: [modelTag]);

  Future<void> clearModel(String modelTag) => removeModel(modelTag);

  Future<({int indexed, int eligible})> coverage({
    required Iterable<RecallAtom> atoms,
    required String modelTag,
    required int dimension,
  }) async {
    final eligible = atoms.where((atom) => !atom.alwaysOn).toList();
    final valid = await loadValid(modelTag: modelTag, dimension: dimension);
    final ids = eligible.map((atom) => atom.id).toSet();
    return (
      indexed: valid.where((row) => ids.contains(row.atomId)).length,
      eligible: eligible.length
    );
  }
}

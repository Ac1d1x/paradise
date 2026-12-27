import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'recall_models.dart';

/// Inverted index over recall cards, powered by SQLite FTS5.
///
/// The `terms` column stores a pre-tokenized, space separated document that
/// mirrors [RecallScorer]'s evidence model: lowercased latin words (stop words
/// filtered), overlapping CJK bigrams plus lone CJK characters, and trigger
/// tokens. Because the index holds plain tokens, FTS5 needs no custom
/// tokenizer for Chinese — a query runs through [tokenizeForFts] too, so both
/// sides of the match speak the same language.
class RecallFts {
  RecallFts(this._db);

  final Database _db;
  bool? _ftsSupported;

  /// True once a probe against the live SQLite build has confirmed FTS5.
  /// Standard Android and sqflite_ffi builds both ship it; a platform without
  /// it degrades to no-op writes and a null search result, and the lexical
  /// scorer keeps working unchanged.
  Future<bool> supported() async {
    if (_ftsSupported != null) return _ftsSupported!;
    try {
      await _db.execute(
          'CREATE VIRTUAL TABLE IF NOT EXISTS recall_atoms_fts USING fts5'
          '(atom_id UNINDEXED, scope UNINDEXED, terms)');
      _ftsSupported = true;
    } catch (_) {
      _ftsSupported = false;
    }
    return _ftsSupported!;
  }

  static Future<void> create(DatabaseExecutor db) => db.execute('''
    CREATE VIRTUAL TABLE IF NOT EXISTS recall_atoms_fts USING fts5(
      atom_id UNINDEXED, scope UNINDEXED, terms)
  ''');

  /// Drops and repopulates the whole index from the authoritative rows, so a
  /// v3 database joins the index with every card it already owned.
  static Future<void> rebuild(DatabaseExecutor db) async {
    await db.execute('DELETE FROM recall_atoms_fts');
    final rows = await db.query('recall_atoms');
    for (final row in rows) {
      final terms = _termsFromRow(row);
      if (terms == null) continue;
      await db.insert('recall_atoms_fts', {
        'atom_id': row['id'] as String,
        'scope': row['scope'] as String,
        'terms': terms,
      });
    }
  }

  static Future<void> upsert(DatabaseExecutor db, RecallAtom atom) => db.insert(
      'recall_atoms_fts', _row(atom),
      conflictAlgorithm: ConflictAlgorithm.replace);

  static Future<void> upsertAll(
      DatabaseExecutor db, Iterable<RecallAtom> atoms) async {
    for (final atom in atoms) {
      await db.insert('recall_atoms_fts', _row(atom),
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  static Future<void> deleteAtom(DatabaseExecutor db, String atomId) =>
      db.delete('recall_atoms_fts', where: 'atom_id = ?', whereArgs: [atomId]);

  static Future<void> deleteScope(DatabaseExecutor db, String scope) =>
      db.delete('recall_atoms_fts', where: 'scope = ?', whereArgs: [scope]);

  /// Atom ids that match [query] inside [scopes], best matches first (bm25
  /// ordered). Returns null when FTS5 is unavailable, so the caller can tell
  /// "no index" apart from "no hits" and fall back to the in-memory scorer
  /// instead of silently shrinking the candidate set.
  Future<Set<String>?> searchCandidateIds(
    Database db, {
    required Set<String> scopes,
    required String query,
    int limit = 128,
  }) async {
    if (scopes.isEmpty) return const {};
    final match = matchExpression(query);
    if (match == null) return const {};
    if (!await supported()) return null;
    final scopeFilter = List.filled(scopes.length, '?').join(', ');
    final rows = await db.rawQuery(
      'SELECT atom_id FROM recall_atoms_fts WHERE recall_atoms_fts MATCH ? '
      'AND scope IN ($scopeFilter) '
      "ORDER BY bm25(recall_atoms_fts) LIMIT ?",
      [match, ...scopes, limit],
    );
    return {for (final row in rows) row['atom_id']! as String};
  }

  /// Builds a safe FTS5 MATCH expression. Every token is double quoted so FTS5
  /// syntax characters arriving in user input (`AND`, `NOT`, `NEAR`, `*`,
  /// parentheses, CJK punctuation) stay literal, and tokens join as OR — a hit
  /// on any token qualifies the card as a candidate. Returns null for a query
  /// that tokenizes to nothing.
  static String? matchExpression(String query) {
    final tokens = tokenizeForFts(query).toSet().toList();
    if (tokens.isEmpty) return null;
    return tokens.map(_quote).join(' OR ');
  }

  static String _quote(String token) => '"${token.replaceAll('"', '')}"';

  static Map<String, Object?> _row(RecallAtom atom) => {
        'atom_id': atom.id,
        'scope': atom.scope,
        'terms': documentTerms(atom),
      };

  static String? _termsFromRow(Map<String, Object?> row) {
    try {
      final triggersRaw = row['triggers'];
      return documentTerms(RecallAtom.fromJson({
        'id': row['id'],
        'scope': row['scope'],
        'kind': row['kind'],
        'text': row['text'],
        'triggers': triggersRaw is String && triggersRaw.isNotEmpty
            ? jsonDecode(triggersRaw) as List
            : <String>[],
        'locked': row['locked'] == 1,
        'alwaysOn': row['always_on'] == 1,
        'version': row['version'],
        if (row['topic_id'] != null) 'topicId': row['topic_id'],
        'createdAt': row['created_at'],
        'updatedAt': row['updated_at'],
      }));
    } catch (_) {
      // A row that no longer parses cannot contribute evidence; the committed
      // card itself is untouched and the next rebuild retries it.
      return null;
    }
  }

  /// The document stored in the `terms` column: card text plus triggers,
  /// all through the shared tokenizer.
  static String documentTerms(RecallAtom atom) =>
      tokenizeForFts(atom.text, atom.triggers).join(' ');
}

/// Same evidence model as the lexical scorer, emitted as a flat token stream
/// for the FTS5 `terms` column and for query parsing: lowercased latin words
/// with stop words removed, overlapping CJK bigrams plus the lone CJK
/// characters, and the [triggers] tokenized the same way.
Iterable<String> tokenizeForFts(String text,
    [List<String> triggers = const []]) sync* {
  yield* _terms(text);
  for (final trigger in triggers) {
    final value = trigger.trim().toLowerCase();
    if (value.isNotEmpty) yield* _terms(value);
  }
}

final _runs = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]+|[\p{L}\p{N}]+',
  unicode: true,
);

final _cjk = RegExp(
  r'^[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]',
  unicode: true,
);

const _stop = {
  'the', 'a', 'an', 'is', 'of', 'in', 'it', 'i', 'you', 'to', 'and', 'we',
  'he', 'she', 'my', 'me', 'your', 'that', 'this', 'for',
};

Iterable<String> _terms(String text) sync* {
  for (final match in _runs.allMatches(text.toLowerCase())) {
    final word = match[0]!;
    if (!_cjk.hasMatch(word)) {
      if (!_stop.contains(word)) yield word;
      continue;
    }
    final points = word.runes.toList();
    // Every CJK character is indexed on its own as well, so a single
    // character query such as a one-character name hits without a bigram.
    for (final point in points) {
      yield String.fromCharCode(point);
    }
    for (var i = 1; i < points.length; i++) {
      yield String.fromCharCodes([points[i - 1], points[i]]);
    }
  }
}

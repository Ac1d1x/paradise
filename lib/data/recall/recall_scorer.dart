import 'dart:math' as math;

import 'recall_models.dart';
import 'recall_vector_store.dart';

typedef _Document = ({Map<String, int> tf, int length, List<Pattern> triggers});

/// BM25 over whole Latin words and overlapping CJK bigrams. Explicit triggers
/// add evidence in either language, including one-character CJK names.
class RecallScorer {
  const RecallScorer();

  static final _runs = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]+|[\p{L}\p{N}]+',
    unicode: true,
  );
  static final _cjk = RegExp(
    r'^[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]',
    unicode: true,
  );
  static const _stop = {
    'the',
    'a',
    'an',
    'is',
    'of',
    'in',
    'it',
    'i',
    'you',
    'to',
    'and',
    'we',
    'he',
    'she',
    'my',
    'me',
    'your',
    'that',
    'this',
    'for',
  };

  static Iterable<String> _terms(String text) sync* {
    for (final match in _runs.allMatches(text)) {
      final word = match[0]!;
      if (!_cjk.hasMatch(word)) {
        if (!_stop.contains(word)) yield word;
        continue;
      }
      final points = word.runes.toList();
      if (points.length == 1) yield word;
      for (var i = 1; i < points.length; i++) {
        yield String.fromCharCodes([points[i - 1], points[i]]);
      }
    }
  }

  static final _documents = <(String, int, String), _Document>{};

  static Pattern _trigger(String value) {
    if (_cjk.hasMatch(value)) return value;
    return RegExp(
        '(^|[^\\p{L}\\p{N}])${RegExp.escape(value)}(\$|[^\\p{L}\\p{N}])',
        unicode: true);
  }

  static _Document _document(RecallAtom atom) {
    final key = (atom.id, atom.version, RecallVectorStore.contentHash(atom));
    final cached = _documents[key];
    if (cached != null) return cached;
    final tf = <String, int>{};
    var length = 0;
    for (final term in _terms(atom.text.toLowerCase())) {
      tf[term] = (tf[term] ?? 0) + 1;
      length++;
    }
    final triggers = atom.triggers
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .map(_trigger)
        .toList();
    if (_documents.length >= 8192) _documents.remove(_documents.keys.first);
    return _documents[key] = (tf: tf, length: length, triggers: triggers);
  }

  List<RecallAtom> rank(String query, Iterable<RecallAtom> atoms,
      {int? limit = 4, double minScore = 0, double triggerBoost = 3}) {
    final text = query.toLowerCase();
    final terms = _terms(text).toSet();
    final docs = {for (final atom in atoms) atom: _document(atom)};
    if (docs.isEmpty || (limit != null && limit <= 0)) return const [];
    final average =
        math.max(1, docs.values.fold(0, (n, d) => n + d.length) / docs.length);
    final idf = {
      for (final term in terms)
        term: math.log(1 +
            (docs.length -
                    docs.values.where((d) => d.tf.containsKey(term)).length +
                    0.5) /
                (docs.values.where((d) => d.tf.containsKey(term)).length +
                    0.5)),
    };
    final ranked = <(RecallAtom, double)>[];
    for (final entry in docs.entries) {
      final atom = entry.key;
      final doc = entry.value;
      var score = 0.0;
      var evidence = 0;
      for (final term in terms) {
        final frequency = doc.tf[term] ?? 0;
        if (frequency == 0) continue;
        evidence++;
        score += idf[term]! *
            frequency *
            2.2 /
            (frequency + 1.2 * (0.25 + 0.75 * doc.length / average));
      }
      final trigger = doc.triggers.any(text.contains);
      final exact = terms.isNotEmpty &&
          doc.length == terms.length &&
          terms.containsAll(doc.tf.keys);
      if (trigger || exact || evidence >= 2) {
        // A trigger alone supplies one unit of evidence even without text overlap.
        final weighted = trigger ? (score + 1) * triggerBoost : score;
        if (weighted >= minScore) ranked.add((atom, weighted));
      }
    }
    ranked.sort((a, b) {
      final byScore = b.$2.compareTo(a.$2);
      return byScore != 0 ? byScore : a.$1.id.compareTo(b.$1.id);
    });
    return ranked
        .take(limit ?? ranked.length)
        .map((row) => row.$1)
        .toList(growable: false);
  }
}

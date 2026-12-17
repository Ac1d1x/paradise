import 'dart:math' as math;

import 'recall_models.dart';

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

  static bool _hasTrigger(String text, String trigger) {
    final value = trigger.trim().toLowerCase();
    if (value.isEmpty) return false;
    if (_cjk.hasMatch(value)) return text.contains(value);
    return RegExp(
            '(^|[^\\p{L}\\p{N}])${RegExp.escape(value)}(\$|[^\\p{L}\\p{N}])',
            unicode: true)
        .hasMatch(text);
  }

  List<RecallAtom> rank(String query, Iterable<RecallAtom> atoms,
      {int? limit = 4, double minScore = 0, double triggerBoost = 3}) {
    final text = query.toLowerCase();
    final terms = _terms(text).toSet();
    final docs = {
      for (final atom in atoms) atom: _terms(atom.text.toLowerCase()).toList()
    };
    if (docs.isEmpty || (limit != null && limit <= 0)) return const [];
    final average =
        math.max(1, docs.values.fold(0, (n, d) => n + d.length) / docs.length);
    final idf = {
      for (final term in terms)
        term: math.log(1 +
            (docs.length -
                    docs.values.where((d) => d.contains(term)).length +
                    0.5) /
                (docs.values.where((d) => d.contains(term)).length + 0.5)),
    };
    final ranked = <(RecallAtom, double)>[];
    for (final entry in docs.entries) {
      final atom = entry.key;
      final doc = entry.value;
      var score = 0.0;
      var evidence = 0;
      for (final term in terms) {
        final frequency = doc.where((t) => t == term).length;
        if (frequency == 0) continue;
        evidence++;
        score += idf[term]! *
            frequency *
            2.2 /
            (frequency + 1.2 * (0.25 + 0.75 * doc.length / average));
      }
      final trigger = atom.triggers.any((t) => _hasTrigger(text, t));
      final exact = terms.isNotEmpty &&
          doc.length == terms.length &&
          terms.containsAll(doc);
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

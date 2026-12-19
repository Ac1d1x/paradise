import 'recall_models.dart';

class RecallFusion {
  const RecallFusion(
      {this.minCosine = 0.55, this.vectorWeight = 0.4, this.k = 20});

  final double minCosine;
  final double vectorWeight;
  final int k;

  List<RecallAtom> rank({
    required List<RecallAtom> lexical,
    required List<({RecallAtom atom, double cosine})> vector,
  }) {
    final eligible = vector.where((row) => row.cosine >= minCosine).toList()
      ..sort((a, b) {
        final similarity = b.cosine.compareTo(a.cosine);
        return similarity != 0 ? similarity : a.atom.id.compareTo(b.atom.id);
      });
    final vectorRank = <String, int>{};
    for (final row in eligible) {
      vectorRank.putIfAbsent(row.atom.id, () => vectorRank.length + 1);
    }
    final lexicalRank = <String, int>{
      for (var i = 0; i < lexical.length; i++) lexical[i].id: i + 1,
    };
    final candidates = <String, RecallAtom>{
      for (final atom in lexical) atom.id: atom,
      for (final row in eligible) row.atom.id: row.atom,
    };
    final scores = <String, double>{};
    for (final entry in candidates.entries) {
      final lex = lexicalRank[entry.key];
      final vec = vectorRank[entry.key];
      scores[entry.key] = (lex == null ? 0 : (1 - vectorWeight) / (k + lex)) +
          (vec == null ? 0 : vectorWeight / (k + vec));
    }
    final rankedIds = candidates.keys.toList()
      ..sort((a, b) {
        final score = scores[b]!.compareTo(scores[a]!);
        return score != 0 ? score : a.compareTo(b);
      });
    return [for (final id in rankedIds) candidates[id]!];
  }
}

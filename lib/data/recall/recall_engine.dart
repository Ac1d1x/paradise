import '../models.dart';
import '../world_book/world_book.dart';
import 'recall_models.dart';
import 'recall_scorer.dart';
import 'recall_fusion.dart';
import 'recall_store.dart';

/// Read-only recall assembly. Snapshots contain the wording sent at the time,
/// while their scope is checked again on every replay.
class RecallEngine {
  RecallEngine(this.store, {RecallScorer scorer = const RecallScorer()})
      : _scorer = scorer;

  final RecallStore store;
  final RecallScorer _scorer;

  String staticMemory(Chat chat) {
    final access = chat.persona.memoryAccess;
    if (!store.settings.enabled || !access.readsRole) return '';
    final sections = <String>[];
    final roleProfile = store.profile(chat.id);
    final role = roleProfile.core.trim();
    if (role.isNotEmpty) sections.add(role);
    final rolePins = [
      for (final atom in store.atoms(chat.id))
        if (atom.alwaysOn) atom.text
    ];
    if (rolePins.isNotEmpty) sections.add(rolePins.join('\n'));
    if (access.readsGlobal) {
      final globalProfile = store.profile(globalRecallScope);
      final global = globalProfile.core.trim();
      if (global.isNotEmpty) sections.add(global);
      final globalPins = [
        for (final atom in store.atoms(globalRecallScope))
          if (atom.alwaysOn) atom.text
      ];
      if (globalPins.isNotEmpty) sections.add(globalPins.join('\n'));
    }
    return sections.join('\n');
  }

  bool canRankVectors(Chat chat, String query) {
    final access = chat.persona.memoryAccess;
    final text = query.trim();
    if (!access.readsRole ||
        text.isEmpty ||
        text.runes.length < store.settings.minQueryChars) {
      return false;
    }
    return store.atoms(chat.id).any((a) => !a.alwaysOn) ||
        (access.readsGlobal &&
            store.atoms(globalRecallScope).any((a) => !a.alwaysOn));
  }

  List<Map<String, dynamic>> snapshot(Chat chat, String query,
      {Set<String> alreadyInjected = const {},
      Iterable<WorldHit> worldHits = const [],
      List<double>? queryVector,
      Map<String, List<double>> atomVectors = const {},
      Set<String>? lexicalCandidateIds,
      List<({RecallAtom atom, double cosine})>? precomputedVectorRanks}) {
    final access = chat.persona.memoryAccess;
    final settings = store.settings;
    final text = query.trim();
    if (!settings.enabled || !access.readsRole || text.isEmpty) return const [];
    final seen = {...alreadyInjected};
    final snapshot = <Map<String, dynamic>>[];
    var remaining = settings.budgetChars;
    bool fits(String id, String content) {
      final size = content.runes.length;
      if (size > remaining || !seen.add(id)) return false;
      remaining -= size;
      return true;
    }

    if (text.runes.length >= settings.minQueryChars) {
      var candidates = [
        ...store.atoms(chat.id),
        if (access.readsGlobal) ...store.atoms(globalRecallScope),
      ];
      // An FTS5 candidate set narrows the BM25 sweep without changing the
      // scorer. A null set (index unavailable) keeps the full-table scan; a
      // trigger-bearing card is always kept so trigger evidence survives the
      // narrowed candidate list (FTS5 terms cover triggers too, but the
      // scorer also boosts them lexically).
      final lexicalIds = lexicalCandidateIds;
      if (lexicalIds != null) {
        candidates = [
          for (final atom in candidates)
            if (lexicalIds.contains(atom.id) || atom.triggers.isNotEmpty) atom
        ];
      }
      // Apply Top-K only after skipping visible cards and oversized results.
      final ranked = _scorer.rank(
        text,
        candidates.where((a) => !a.alwaysOn),
        limit: null,
        minScore: settings.minScore,
        triggerBoost: settings.triggerBoost,
      );
      final candidatesById = {for (final atom in candidates) atom.id: atom};
      final vectorRanks = <({RecallAtom atom, double cosine})>[];
      if (settings.hybridEnabled && precomputedVectorRanks != null) {
        // Resident-index ranks arrive pre-scored; apply the same permission
        // checks as the in-request path before fusion.
        for (final row in precomputedVectorRanks) {
          final atom = candidatesById[row.atom.id];
          if (atom == null || atom.alwaysOn) continue;
          vectorRanks.add((atom: atom, cosine: row.cosine));
        }
      } else if (settings.hybridEnabled && queryVector != null) {
        for (final entry in atomVectors.entries) {
          final atom = candidatesById[entry.key];
          if (atom == null ||
              atom.alwaysOn ||
              entry.value.length != queryVector.length) {
            continue;
          }
          var cosine = 0.0;
          for (var i = 0; i < queryVector.length; i++) {
            cosine += queryVector[i] * entry.value[i];
          }
          vectorRanks.add((atom: atom, cosine: cosine));
        }
      }
      final fused = settings.hybridEnabled &&
              (queryVector != null || precomputedVectorRanks != null)
          ? RecallFusion(
                  minCosine: settings.minCosine,
                  vectorWeight: settings.vectorWeight)
              .rank(lexical: ranked, vector: vectorRanks)
          : ranked;
      for (final atom in fused) {
        if (!fits(atom.id, atom.text)) continue;
        snapshot.add({'id': atom.id, 'scope': atom.scope, 'text': atom.text});
        if (snapshot.length == settings.topK) return snapshot;
      }
    }
    if (!settings.absorbWorldLore) return snapshot;
    for (final hit in worldHits) {
      final content = hit.entry.content.trim();
      if (hit.constant ||
          hit.entry.inclusionGroup.trim().isNotEmpty ||
          hit.entry.position == EntryPosition.atDepth ||
          content.isEmpty) {
        continue;
      }
      final id = 'world:${hit.book.id}:${hit.entry.id}';
      if (!fits(id, content)) continue;
      snapshot.add({
        'id': id,
        'scope': chat.id,
        'text': content,
        'bookId': hit.book.id,
        'entryId': hit.entry.id,
      });
      if (snapshot.length == settings.topK) break;
    }
    return snapshot;
  }

  /// Replay and deduplication must use exactly the same permission checks.
  Iterable<({String id, String text})> replay(Chat chat, Msg message,
      {bool Function(String bookId, String entryId)? worldEntryActive}) sync* {
    final access = chat.persona.memoryAccess;
    if (!store.settings.enabled ||
        !access.readsRole ||
        !message.out ||
        message.service ||
        message.recalled) {
      return;
    }
    final raw = message.data['recallSnapshot'];
    if (raw is! List) return;
    for (final item in raw.whereType<Map>()) {
      final id = item['id'];
      final text = item['text'];
      final scope = item['scope'];
      if (id is! String || text is! String) continue;
      if (scope != chat.id &&
          !(scope == globalRecallScope && access.readsGlobal)) {
        continue;
      }
      if (id.startsWith('world:')) {
        final parts = id.split(':');
        final bookId = item['bookId'] ?? (parts.length >= 3 ? parts[1] : null);
        final entryId = item['entryId'] ?? (parts.length >= 3 ? parts[2] : null);
        if (!store.settings.absorbWorldLore ||
            scope != chat.id ||
            bookId is! String ||
            entryId is! String ||
            !(chat.persona.worldBookIds ?? const []).contains(bookId) ||
            !(worldEntryActive?.call(bookId, entryId) ?? false)) {
          continue;
        }
      } else if (store.atom(id)?.scope != scope) {
        continue;
      }
      yield (id: id, text: text);
    }
  }
}

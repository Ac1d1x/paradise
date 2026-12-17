import '../models.dart';
import '../world_book/world_book.dart';
import 'recall_models.dart';
import 'recall_scorer.dart';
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
    if (!access.readsRole) return '';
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

  List<Map<String, dynamic>> snapshot(Chat chat, String query,
      {Set<String> alreadyInjected = const {},
      Iterable<WorldHit> worldHits = const []}) {
    final access = chat.persona.memoryAccess;
    if (!access.readsRole || query.trim().isEmpty) return const [];
    final candidates = <RecallAtom>[
      ...store.atoms(chat.id),
      if (access.readsGlobal) ...store.atoms(globalRecallScope),
    ];
    final picked = <RecallAtom>[];
    for (final atom
        in _scorer.rank(query, candidates.where((a) => !a.alwaysOn))) {
      if (!alreadyInjected.contains('atom:${atom.id}') &&
          !picked.any((item) => item.id == atom.id)) {
        picked.add(atom);
      }
    }
    final snapshot = [
      for (final atom in picked.take(4))
        {'id': atom.id, 'scope': atom.scope, 'text': atom.text}
    ];
    var chars = snapshot.fold<int>(
        0, (sum, item) => sum + (item['text'] as String).length);
    for (final hit in worldHits) {
      if (hit.constant ||
          hit.entry.inclusionGroup.trim().isNotEmpty ||
          hit.entry.position == EntryPosition.atDepth ||
          hit.entry.content.trim().isEmpty) {
        continue;
      }
      final id = 'world:${hit.book.id}:${hit.entry.id}';
      if (alreadyInjected.contains(id) ||
          snapshot.length >= 4 ||
          chars + hit.entry.content.length > 1000) {
        continue;
      }
      snapshot.add({
        'id': id,
        'scope': chat.id,
        'text': hit.entry.content.trim(),
        'bookId': hit.book.id,
        'entryId': hit.entry.id,
      });
      chars += hit.entry.content.length;
    }
    return snapshot;
  }

  List<Map<String, dynamic>> visibleSnapshots(Chat chat) {
    final access = chat.persona.memoryAccess;
    if (!access.readsRole) return const [];
    final visible = <Map<String, dynamic>>[];
    final checkpoint = store.checkpoint(chat.id);
    var afterCheckpoint = checkpoint == null;
    for (final message in chat.msgs) {
      if (!afterCheckpoint) {
        if (message.id == checkpoint!.upToMessageId) afterCheckpoint = true;
        continue;
      }
      if (message.out &&
          !message.service &&
          !message.recalled &&
          !message.edited) {
        final raw = message.data['recallSnapshot'];
        if (raw is List) {
          for (final item in raw.whereType<Map>()) {
            final value = item.cast<String, dynamic>();
            if ((value['scope'] == chat.id ||
                    (value['scope'] == globalRecallScope &&
                        access.readsGlobal)) &&
                value['id'] is String &&
                value['text'] is String) {
              visible.add(value);
            }
          }
        }
      }
    }
    return visible;
  }
}

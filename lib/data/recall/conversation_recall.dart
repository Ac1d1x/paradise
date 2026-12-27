import '../ai/content.dart';
import '../ai/conversation_model.dart';
import '../models.dart';
import '../conversation/chat_persistence.dart';
import '../world_book/world_book.dart';
import '../conversation/conversation_world_tail.dart';
import 'recall_engine.dart';
import 'recall_models.dart';
import 'recall_store.dart';
import 'embedding/embedder.dart';

Set<String> recalledWorldIds(Chat chat, RecallStore? recall, WorldContext world,
    {Set<String>? visibleMessageIds}) {
  if (recall == null) return const {};
  final engine = RecallEngine(recall);
  return {
    for (final message in chat.msgs)
      if (visibleMessageIds == null || visibleMessageIds.contains(message.id))
      for (final item in engine.replay(chat, message,
          worldEntryActive: (book, entry) => EntryPosition.values
              .expand(world.of)
              .any((hit) => hit.book.id == book && hit.entry.id == entry)))
        if (item.id.startsWith('world:')) item.id,
  };
}

List<ChatTurn> renderRequestHistory(Chat chat, List<ChatTurn> turns,
    RecallStore? recall, WorldContext world, String anchor) {
  final cleanTurns = [
    for (final turn in turns)
      ChatTurn(turn.role, [
        for (final part in turn.content)
          if (part is! TextPart ||
              !part.text.contains('[WORLD LORE — triggered this turn]'))
            part,
      ], sourceId: turn.sourceId),
  ];
  final visible = turns.map((turn) => turn.sourceId).whereType<String>().toSet();
  return attachWorldTail(
    chat,
    world,
    renderRecallHistory(chat, cleanTurns, recall, only: anchor, world: world),
    recalledWorldIds:
        recalledWorldIds(chat, recall, world, visibleMessageIds: visible),
  );
}

List<ChatTurn> renderRecallHistory(
    Chat chat, List<ChatTurn> turns, RecallStore? recall,
    {String? only, WorldContext? world}) {
  if (recall == null || !recall.settings.enabled) return turns;
  final engine = RecallEngine(recall);
  final messages = {
    for (final message in chat.msgs)
      if (only == null || message.id == only) message.id: message
  };
  final out = List<ChatTurn>.of(turns);
  for (var i = 0; i < out.length; i++) {
    final turn = out[i];
    final message = messages[turn.sourceId];
    if (message == null) continue;
    final lines = engine
        .replay(chat, message,
            worldEntryActive: (bookId, entryId) =>
                world != null &&
                EntryPosition.values.expand(world.of).any(
                    (hit) => hit.book.id == bookId && hit.entry.id == entryId))
        .map((item) => '• ${item.text}');
    if (lines.isEmpty) continue;
    out[i] = ChatTurn(
        turn.role,
        [
          TextPart('[RECALLED FOR THIS TURN]\n${lines.join('\n')}'),
          ...turn.content
        ],
        sourceId: turn.sourceId);
  }
  return out;
}

Future<bool> prepareRecallSnapshot(
  Chat chat,
  ChatPersistence persistence, {
  required String? anchorId,
  required WorldContext world,
  required Set<String> visibleMessageIds,
}) async {
  final recall = persistence.recall;
  if (recall == null ||
      !recall.settings.enabled ||
      anchorId == null ||
      !chat.persona.memoryAccess.readsRole) {
    return false;
  }
  final anchor =
      chat.msgs.where((message) => message.id == anchorId).firstOrNull;
  if (anchor == null ||
      !anchor.out ||
      anchor.service ||
      anchor.recalled ||
      anchor.data.containsKey('recallSnapshot') ||
      !visibleMessageIds.contains(anchor.id)) {
    return false;
  }
  final engine = RecallEngine(recall);
  final query = anchor.text;
  final access = chat.persona.memoryAccess;
  final vectors = persistence.recallVectors;
  final epoch = vectors?.generation;
  final scopes = {chat.id, if (access.readsGlobal) globalRecallScope};
  // FTS5 narrows the lexical sweep to inverted-index candidates. A null set
  // (FTS5 unavailable) falls back to the full in-memory scorer unchanged.
  Set<String>? lexicalCandidateIds;
  try {
    lexicalCandidateIds = await recall
        .searchFtsCandidateIds(scopes: scopes, query: query, limit: 128)
        .timeout(const Duration(milliseconds: 300));
  } catch (_) {
    lexicalCandidateIds = null;
  }
  int? modelGeneration;
  List<double>? queryVector;
  List<({String atomId, double cosine})> vectorRanks = const [];
  if (recall.settings.hybridEnabled &&
      vectors != null &&
      engine.canRankVectors(chat, query)) {
    try {
      final embedded = await RecallEmbeddingRuntime.embedQuery(query)
          .timeout(const Duration(milliseconds: 1500));
      modelGeneration = embedded.generation;
      queryVector = embedded.vector;
      // Resident arena search: Int8 coarse over every in-scope vector plus
      // exact Float32 rerank. Replaces the old full-table loadValid drag.
      vectorRanks = await vectors
          .searchResidentTopK(
            embedded.vector,
            modelTag: RecallEmbeddingRuntime.modelTag,
            dimension: 512,
            scopes: scopes,
            topK: 32,
          )
          .timeout(const Duration(milliseconds: 500));
    } catch (_) {
      // Retrieval remains lexical if the model is unavailable or too slow.
    }
  }
  final written = await persistence.committed(() async {
    if (!persistence.owns(chat) ||
        anchor.recalled ||
        !chat.msgs.contains(anchor) ||
        anchor.data.containsKey('recallSnapshot') ||
        !recall.settings.enabled ||
        !chat.persona.memoryAccess.readsRole) {
      return false;
    }
    List<({RecallAtom atom, double cosine})>? precomputedVectorRanks;
    if (query != anchor.text ||
        access != chat.persona.memoryAccess ||
        modelGeneration != RecallEmbeddingRuntime.generation ||
        epoch != vectors?.generation ||
        !recall.settings.hybridEnabled) {
      queryVector = null;
    } else {
      // The resident search returns raw hits; resolve atoms here and apply
      // exactly the staleness checks the loadValid path used (version and
      // scope), so a card edited between embedding and commit cannot leak.
      final resolved = <({RecallAtom atom, double cosine})>[];
      for (final hit in vectorRanks) {
        final atom = recall.atom(hit.atomId);
        if (atom == null ||
            atom.alwaysOn ||
            (atom.scope != chat.id &&
                !(access.readsGlobal && atom.scope == globalRecallScope))) {
          continue;
        }
        resolved.add((atom: atom, cosine: hit.cosine));
      }
      precomputedVectorRanks = resolved;
    }
    final already = {
      for (final message in chat.msgs)
        if (visibleMessageIds.contains(message.id))
          for (final item in engine.replay(chat, message,
              worldEntryActive: (bookId, entryId) => EntryPosition.values
                  .expand(world.of)
                  .any((hit) =>
                      hit.book.id == bookId && hit.entry.id == entryId)))
            item.id,
    };
    anchor.data['recallSnapshot'] = engine.snapshot(chat, anchor.text,
        alreadyInjected: already,
        queryVector: queryVector,
        precomputedVectorRanks: precomputedVectorRanks,
        lexicalCandidateIds: lexicalCandidateIds,
        worldHits: EntryPosition.values.expand(world.of));
    return true;
  });
  if (written) await persistence.flush();
  return written &&
      engine
          .replay(chat, anchor,
              worldEntryActive: (bookId, entryId) => EntryPosition.values
                  .expand(world.of)
                  .any((hit) =>
                      hit.book.id == bookId && hit.entry.id == entryId))
          .isNotEmpty;
}

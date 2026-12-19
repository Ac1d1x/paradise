import '../ai/content.dart';
import '../ai/conversation_model.dart';
import '../models.dart';
import '../conversation/chat_persistence.dart';
import '../world_book/world_book.dart';
import 'recall_engine.dart';
import 'recall_models.dart';
import 'recall_vector_store.dart';
import 'recall_store.dart';
import 'embedding/embedder.dart';

List<ChatTurn> renderRecallHistory(
    Chat chat, List<ChatTurn> turns, RecallStore? recall,
    {String? only}) {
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
    final lines = engine.replay(chat, message).map((item) => '• ${item.text}');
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
  int? modelGeneration;
  List<double>? queryVector;
  List<VerifiedVector> rows = const [];
  if (recall.settings.hybridEnabled &&
      vectors != null &&
      engine.canRankVectors(chat, query)) {
    try {
      final result = await (
        RecallEmbeddingRuntime.embedQuery(query),
        vectors.loadValid(
            modelTag: RecallEmbeddingRuntime.modelTag,
            dimension: 512,
            scopes: {chat.id, if (access.readsGlobal) globalRecallScope}),
      ).wait.timeout(const Duration(milliseconds: 1500));
      modelGeneration = result.$1.generation;
      queryVector = result.$1.vector;
      rows = result.$2;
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
    final atomVectors = <String, List<double>>{};
    if (query != anchor.text ||
        access != chat.persona.memoryAccess ||
        modelGeneration != RecallEmbeddingRuntime.generation ||
        epoch != vectors?.generation ||
        !recall.settings.hybridEnabled) {
      queryVector = null;
    } else {
      for (final row in rows) {
        final atom = recall.atom(row.atomId);
        if (atom == null ||
            atom.alwaysOn ||
            atom.version != row.version ||
            (atom.scope != chat.id &&
                !(access.readsGlobal && atom.scope == globalRecallScope)) ||
            RecallVectorStore.contentHash(atom) != row.hash) {
          continue;
        }
        atomVectors[row.atomId] = row.vector;
      }
    }
    final already = {
      for (final message in chat.msgs)
        if (visibleMessageIds.contains(message.id))
          for (final item in engine.replay(chat, message)) item.id,
    };
    anchor.data['recallSnapshot'] = engine.snapshot(chat, anchor.text,
        alreadyInjected: already,
        queryVector: queryVector,
        atomVectors: atomVectors,
        worldHits: EntryPosition.values.expand(world.of));
    return true;
  });
  if (written) await persistence.flush();
  return written && engine.replay(chat, anchor).isNotEmpty;
}

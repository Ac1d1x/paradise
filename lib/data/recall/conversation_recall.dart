import '../ai/content.dart';
import '../ai/conversation_model.dart';
import '../models.dart';
import '../conversation/chat_persistence.dart';
import '../world_book/world_book.dart';
import 'recall_engine.dart';
import 'recall_store.dart';
import 'embedding/embedder.dart';

List<ChatTurn> renderRecallHistory(
    Chat chat, List<ChatTurn> turns, RecallStore? recall, {String? only}) {
  if (recall == null || !recall.settings.enabled) return turns;
  final engine = RecallEngine(recall);
  final messages = {for (final message in chat.msgs) if (only == null || message.id == only) message.id: message};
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
  List<double>? queryVector;
  var atomVectors = <String, List<double>>{};
  if (recall.settings.hybridEnabled && persistence.recallVectors != null &&
      RecallEmbeddingRuntime.isLoaded && engine.canRankVectors(chat, anchor.text)) {
    try {
      final vectorStore = persistence.recallVectors;
      final futures = <Future<void>>[
        RecallEmbeddingRuntime.embed(anchor.text).then((value) {
          queryVector = value;
        }),
      ];
      if (vectorStore != null) {
        futures.add(vectorStore
            .loadValid(
                modelTag: RecallEmbeddingRuntime.modelTag, dimension: 512)
            .then((rows) {
          atomVectors = {for (final row in rows) row.atomId: row.vector};
        }));
      }
      await Future.wait(futures).timeout(const Duration(milliseconds: 1500));
    } catch (_) {
      queryVector = null;
      atomVectors = {};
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

import '../db.dart';
import '../recall/recall_models.dart';

Future<({List<Map<String, dynamic>> chats, Map<String, dynamic>? recall})>
    exportCommittedChats(ChatDb db) async {
  void corrupt(Object error) => throw error;
  final chats = await db.loadChats(onSkipped: corrupt);
  for (final chat in chats) {
    chat.msgs.addAll(await db.loadMsgs(chat.id, onSkipped: corrupt));
  }
  return (
    chats: [for (final c in chats) c.toJson()],
    recall: {
      globalRecallScope: db.recall.exportScope(globalRecallScope),
      for (final c in chats) c.id: db.recall.exportScope(c.id),
    }
  );
}

import '../ai/content.dart';
import '../ai/conversation_model.dart';
import '../models.dart';
import '../conversation/chat_persistence.dart';
import '../world_book/world_book.dart';
import 'recall_engine.dart';
import 'recall_models.dart';
import 'recall_store.dart';

List<ChatTurn> renderRecallHistory(Chat chat, List<ChatTurn> turns, RecallStore? recall) {
  if (recall == null) return turns;
  final visibleIds = turns.map((turn) => turn.sourceId).whereType<String>().toSet();
  final out = List<ChatTurn>.of(turns);
  for (var i = 0; i < out.length; i++) {
    final turn = out[i];
    if (turn.sourceId == null) continue;
    final message = chat.msgs.where((m) => m.id == turn.sourceId).firstOrNull;
    if (message == null || !visibleIds.contains(message.id) || message.recalled || message.edited || !message.out) continue;
    final raw = message.data['recallSnapshot'];
    if (raw is! List) continue;
    final lines = <String>[];
    for (final item in raw.whereType<Map>()) {
      final value = Map<String, dynamic>.from(item);
      final scope = value['scope'];
      final id = value['id'];
      final allowed = chat.persona.memoryAccess.readsRole &&
          (scope == chat.id || (scope == globalRecallScope && chat.persona.memoryAccess.readsGlobal));
      if (!allowed || id is! String || value['text'] is! String) continue;
      if (!id.startsWith('world:') && recall.atom(id) == null) continue;
      lines.add('• ${value['text']}');
    }
    if (lines.isEmpty) continue;
    out[i] = ChatTurn(turn.role, [TextPart('[RECALLED FOR THIS TURN]\n${lines.join('\n')}'), ...turn.content], sourceId: turn.sourceId);
  }
  return out;
}

Future<bool> prepareRecallSnapshot(Chat chat, ChatPersistence persistence, {
  required String? anchorId,
  required WorldContext world,
  required Set<String> visibleMessageIds,
}) async {
  final recall = persistence.recall;
  if (recall == null || anchorId == null || !chat.persona.memoryAccess.readsRole) return false;
  final anchor = chat.msgs.where((message) => message.id == anchorId).firstOrNull;
  if (anchor == null || !anchor.out || anchor.service || anchor.recalled ||
      anchor.data.containsKey('recallSnapshot') || !visibleMessageIds.contains(anchor.id)) return false;
  final already = <String>{};
  for (final message in chat.msgs) {
    if (!visibleMessageIds.contains(message.id) || message.recalled || message.edited) {
      continue;
    }
    final raw = message.data['recallSnapshot'];
    if (raw is! List) continue;
    for (final entry in raw.whereType<Map>()) {
      final item = Map<String, dynamic>.from(entry);
      if (item['id'] is String) already.add(item['id'] as String);
    }
  }
  final snapshot = RecallEngine(recall).snapshot(chat, anchor.text,
    alreadyInjected: already, worldHits: EntryPosition.values.expand(world.of));
  await persistence.committed(() async {
    if (!persistence.owns(chat) || anchor.recalled || !chat.msgs.contains(anchor)) return;
    if (!anchor.data.containsKey('recallSnapshot')) anchor.data['recallSnapshot'] = snapshot;
  });
  await persistence.flush();
  return true;
}

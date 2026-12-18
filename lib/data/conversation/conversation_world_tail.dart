import '../ai/content.dart';
import '../ai/wire.dart';
import '../models.dart';
import '../settings/store_settings.dart';
import '../world_book/world_book.dart';

List<ChatTurn> attachWorldTail(
  StoreSettings settings,
  Chat chat,
  WorldContext world,
  List<ChatTurn> turns,
) {
  final lore = world
      .dynamicTriggerText(
        include: (hit) =>
            !settings.recall.absorbsLore ||
            chat.persona.memoryAccess == MemoryAccess.off ||
            hit.entry.inclusionGroup.trim().isNotEmpty,
      )
      .trim();
  if (lore.isEmpty) return turns;
  final block = TextPart('\n\n[WORLD LORE — triggered this turn]\n$lore',
      ephemeral: true);
  for (var i = turns.length - 1; i >= 0; i--) {
    if (turns[i].role != 'user') continue;
    final out = List<ChatTurn>.of(turns);
    final last = out[i];
    out[i] = ChatTurn(last.role, [...last.content, block],
        sourceId: last.sourceId);
    return out;
  }
  return [...turns, ChatTurn('user', [block])];
}

import '../ai/content.dart';
import '../ai/wire.dart';
import '../models.dart';
import '../world_book/world_book.dart';

List<ChatTurn> attachWorldTail(
    Chat chat, WorldContext world, List<ChatTurn> turns,
    {Set<String> recalledWorldIds = const {}}) {
  final lore = world
      .dynamicTriggerText(
        include: (hit) =>
            !recalledWorldIds.contains('world:${hit.book.id}:${hit.entry.id}'),
      )
      .trim();
  if (lore.isEmpty) return turns;
  final block = TextPart('\n\n[WORLD LORE — triggered this turn]\n$lore',
      ephemeral: true);
  for (var i = turns.length - 1; i >= 0; i--) {
    if (turns[i].role != 'user') continue;
    final out = List<ChatTurn>.of(turns);
    final last = out[i];
    out[i] =
        ChatTurn(last.role, [...last.content, block], sourceId: last.sourceId);
    return out;
  }
  return [
    ...turns,
    ChatTurn('user', [block])
  ];
}

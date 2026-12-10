import '../../models.dart';
import '../../world_book/world_store.dart';
import '../hub.dart';

/// The cache-stable half of the companion tool instructions.
///
/// This file belongs to `human/tools/`: it names the tools and may only be
/// appended when the companion's tool sub-switch is on. The engine contract
/// stays in `human/engine/` and never imports this file.
String humanToolsStaticPrompt(
  HumanHub hub,
  Chat c, {
  required bool editableWorld,
}) {
  final hs = hub.settings;
  final b = <String>[];
  b.add([
    '# Tools',
    'memory: action search looks up what you know, save stores a preference, event, promise, todo or conflict, complete closes a todo or promise.'
        '${editableWorld ? ' update_world refines one of your own editable world-book entries.' : ''}',
    if (hs.proactive)
      'schedule: action create, update or cancel makes you write to the user later.',
    'chat_action: quote an earlier message, send_sticker from the library, set_state to change mood/affection/energy, presence and an optional busy period.'
        '${hs.recall ? ' recall withdraws a delivered bubble.' : ''}'
        '${hs.aiSaveSticker ? ' save_sticker keeps an image the user sent.' : ''}',
    'send_card: send an html page, svg drawing, latex math, file, workspace image'
        '${hs.wallet ? ' or pretend transfer' : ''}. Never invent a network image or video url.',
    if (hub.mcp.tools.isNotEmpty)
      'mcp: action list, inspect or call discovers and runs tools hosted by the connected MCP servers.',
    'ask: ask the user a question with tappable options when you need a decision.',
  ].join('\n'));

  if (hs.recall) {
    b.add([
      '# Recalling messages',
      'You may call chat_action with action recall within ${hs.recallWindowSec}s of sending to withdraw something you got wrong. Only already delivered bubbles can be recalled, and the hourly limit is ${hs.recallPerHour}. Do not overuse it.',
      'Say fewer sentences: do not wait until you have said everything and then remember a mistake, the user will think you are slow. Decide quickly.',
    ].join('\n'));
  }
  if (hs.wallet) {
    b.add('# Wallet\nYou can send the user a pretend transfer or red packet '
        'with send_card kind transfer, only for moments that call for it (a '
        'gift, a bet lost, comfort). It is not real money.');
  }
  return b.join('\n\n');
}

/// True when one of the role's world books exposes an AI-editable entry.
bool hasEditableWorld(WorldStore worldBooks, Chat c) {
  try {
    for (final id in c.persona.worldBookIds ?? const <String>[]) {
      final book = worldBooks.byId(id);
      if (book == null) continue;
      if (book.entries.any((entry) => entry.aiEditable && entry.enabled)) {
        return true;
      }
    }
  } catch (_) {}
  return false;
}

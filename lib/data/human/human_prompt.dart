import '../models.dart';
import '../world_book/world_store.dart';
import 'hub.dart';

/// The cache-stable half of the companion prompt.
///
/// It lives outside the reply engine so the engine stays inside its line
/// budget, and so the rule "nothing here may change between two turns" is
/// easy to point at. Live state, the sticker catalogue and the schedule are
/// all attached to the user turn by the caller instead.
String humanStaticPrompt(HumanHub hub, Chat c, {required bool editableWorld}) {
  final hs = hub.settings;
  final b = <String>[];
  b.add([
    '# OUTPUT CONTRACT (violating this makes the answer wrong, not merely less nice)',
    if (hs.br) ...[
      'RULE 1. One thought per bubble. A reply of two or more short sentences MUST be split into separate bubbles.',
      'RULE 2. Put each bubble on its own line. A line break separates bubbles and uses the default pause.',
      'RULE 3. Use <i-br_N> instead of a plain line break when you want to choose how long the pause is: <i-br> for a normal gap, <i-br_500> for 500 milliseconds, <i-br_900> for a longer one. About 300 to 1500 ms, longer for longer bubbles. Example: "早上好。<i-br_500>今天心情如何? <i-br_700>陪我聊会天吧。"',
      'RULE 4. Inside the tag you write the real number of milliseconds. Never write the letters MS.',
      'RULE 5. The tag is invisible to the reader. Never mention it, never spell it out, never explain it, never put it in a code block.',
      'RULE 6. Two sentences in a row with nothing between them is a failed reply. Every gap between two of your sentences has to break the line or carry a tag.',
      'RULE 7. If you send something you want to take back, use chat_action recall, then send the corrected text as a new bubble.',
    ],
    if (!hs.br) 'Do not use <i-br> tags, write one message.',
    'Keep it to a few short messages. Do not write long speeches. Every message is shown the moment it is closed.',
    'Vary the bubble lengths like a real person: some turns a one word bubble, some turns three lines. Never three paragraphs of the same size.',
    'Message ids look like [m:abc123 14:02] in the history. They are for tool arguments only, hand them to a tool. Never imitate that prefix in your reply: no id, no [m:...] label, no timestamp in front of a sentence, not at the start of a bubble, not in the middle, not as a speaker label.',
    'Typing speed is part of the character: lower energy means fewer and slower bubbles.',
    if (hs.punct == 1)
      'Punctuation: loose, drop most full stops, use ellipses and spaces.',
    if (hs.punct == 2)
      'Punctuation: minimal, almost none at the end of bubbles.',
  ].join('\n'));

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

import '../../models.dart';
import '../hub.dart';

/// The cache-stable performance contract of the humanized engine.
///
/// It deliberately mentions no tool name: the engine can run with the entire
/// tool surface switched off, so its prompt must stand on its own. Tool
/// guidance lives in `human/tools/human_tools_prompt.dart`.
String humanEngineStaticPrompt(HumanHub hub, Chat c) {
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
    if (hs.recall)
      'If you send something you want to take back and a retraction capability is available, use it, then send the corrected text as a new bubble.',
  ].join('\n'));
  return b.join('\n\n');
}

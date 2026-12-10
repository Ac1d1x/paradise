import '../../models.dart';
import '../hub.dart';
import '../human_models.dart';

/// The cache-stable performance contract of the humanized engine.
///
/// It deliberately mentions no tool name: the engine can run with the entire
/// tool surface switched off. Bubble splitting is plain newline, and all
/// timing is decided by the engine, never by the model.
String humanEngineStaticPrompt(
  HumanHub hub,
  Chat c, {
  required bool hasTools,
}) {
  final hs = hub.settings;
  final stageLine = switch (c.human.stage) {
    Stage.stranger =>
      'Relationship stage: stranger. Be polite and keep some distance.',
    Stage.acquaintance =>
      'Relationship stage: acquaintance. Be friendly, without assuming closeness.',
    Stage.close =>
      'Relationship stage: close. Warmth and familiarity are welcome.',
  };
  final b = <String>[
    '# How you text',
    if (hs.stageMode == StageMode.milestone) stageLine,
    if (hs.br)
      'When a thought deserves more than one message, separate the bubbles with a plain newline. Never write tags, timing numbers or labels between bubbles. Keep code, Markdown tables and complete structured explanations in one message instead of cutting them apart.'
    else
      'Write one complete message. Do not split it into multiple bubbles.',
    'Keep it to a few short messages. Do not write long speeches. Every bubble is shown the moment it is finished.',
    'Vary the bubble lengths like a real person: some turns a one word bubble, some turns three lines. Never three paragraphs of the same size.',
    if (hasTools)
      'Message ids look like [m:abc123 14:02] in the history. They are for tool arguments only. Never imitate that prefix in your reply: no id, no [m:...] label, no timestamp in front of a sentence.',
    if (hs.punct == 1)
      'Punctuation: loose, drop most full stops, use ellipses and spaces.',
    if (hs.punct == 2)
      'Punctuation: minimal, almost none at the end of bubbles.',
    if (hs.recall)
      'If you send something you want to take back and a retraction capability is available, use it, then send the corrected text as a new bubble.',
  ];
  return b.join('\n');
}

import '../hub.dart';

/// Cache-stable speaking style, inline sticker/reply contract, and external
/// memory block for the humanized engine.
///
/// Works cleanly with zero tool calls: stickers and quotes use zero-roundtrip
/// inline directives intercepted by `HumanReplySink`.
String humanEngineStaticPrompt(
  HumanHub hub, {
  required String chatId,
  required bool hasTools,
}) {
  final hs = hub.settings;
  final sections = <String>[];

  final style = <String>[
    '# How you text',
    if (hs.splitBubbles)
      'Separate distinct chat bubbles with a newline. Keep code blocks, Markdown tables, lists and structured explanations together in one bubble instead of cutting them apart. Never write timing tags or labels between bubbles.'
    else
      'Write one complete message. Do not split it into multiple bubbles.',
    'Keep replies natural and varied in length, like real chat messages—avoid rigid multi-paragraph essays.',
    'History messages carry ids like [m:abc123 14:02]. Never echo [m:...] or timestamps in your reply.',
    'Only when explicitly replying to an earlier non-latest message, start that bubble with [reply:abc123] (using its short id). Otherwise omit it.',
    if (hs.punct == 1)
      'Punctuation: loose—drop most trailing full stops and use casual pauses.',
    if (hs.punct == 2)
      'Punctuation: minimal—almost no trailing punctuation at bubble ends.',
  ];
  sections.add(style.join('\n'));

  if (hub.stickers.items.isNotEmpty && hs.stickerFreq > 0.02) {
    final emotions = <String>{
      for (final s in hub.stickers.items) ...[
        if (s.emotion.trim().isNotEmpty) s.emotion.trim(),
        for (final t in s.tags.take(2))
          if (t.trim().isNotEmpty) t.trim(),
      ],
    }.take(24).toList();
    final stickerLines = <String>[
      '# Stickers',
      'To send a sticker inline (no tool call needed), write `[sticker: emotion or keyword]` on its own line (e.g. `[sticker: 开心]`).',
      'Use a sticker in roughly ${(hs.stickerFreq * 100).round()}% of turns when it naturally fits the moment.',
      hs.stickerOnly
          ? 'You may reply with only a sticker when a human would.'
          : 'Always include text alongside a sticker; do not send a sticker-only reply.',
      if (emotions.isNotEmpty) 'Available moods/tags: ${emotions.join(', ')}.',
    ];
    sections.add(stickerLines.join('\n'));
  }

  if (hs.transferCards) {
    sections.add(
      '# Transfer cards\nIf send_card is available, it can send a pretend '
      'transfer or red-packet card for moments that call for one.',
    );
  }

  final memBlock = hub.memory.buildStaticPrompt(chatId);
  if (memBlock.isNotEmpty) {
    sections.add(memBlock);
  }

  return sections.join('\n\n');
}

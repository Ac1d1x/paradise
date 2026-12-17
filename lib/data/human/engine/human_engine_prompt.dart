import '../hub.dart';

/// Cache-stable speaking style, inline sticker/reply contract, and external
/// memory block for the humanized engine.
///
/// Works cleanly with zero tool calls: stickers and quotes use zero-roundtrip
/// inline directives intercepted by `HumanReplySink`.
String humanEngineStaticPrompt(
  HumanHub hub, {
  required String chatId,
  bool voiceBubbles = false,
}) {
  final hs = hub.settings;
  final sections = <String>[];

  final style = <String>[
    '# How you text',
    if (hs.splitBubbles)
      'Newline per bubble. Keep code, tables, lists and structured explanations intact. No timing tags or labels.'
    else
      'Write a single bubble.',
    'Text naturally. Never echo user labels like [1 14:02] or [2], or timestamps.',
    if (voiceBubbles)
      'Own line: [voice: short spoken line]. Use sparingly, 1-2 sentences.',
    'Prefix a bubble with [reply:3] only to quote an earlier user message by number, never the latest.',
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
      'Own line: `[sticker: mood]`. '
          '${hs.stickerOnly ? 'Sticker-only replies allowed.' : 'Always pair with text.'}',
      if (emotions.isNotEmpty) 'Tags: ${emotions.join(', ')}.',
    ];
    sections.add(stickerLines.join('\n'));
  }

  final memBlock = hub.memory.buildStaticPrompt(chatId);
  if (memBlock.isNotEmpty) {
    sections.add(memBlock);
  }

  return sections.join('\n\n');
}

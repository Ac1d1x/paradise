import '../hub.dart';

/// Cache-stable speaking style, inline sticker/reply contract, and external
/// memory block for the humanized engine.
///
/// Works cleanly with zero tool calls: stickers and quotes use zero-roundtrip
/// inline directives intercepted by `HumanReplySink`.
String humanEngineStaticPrompt(
  HumanHub hub, {
  required String chatId,
}) {
  final hs = hub.settings;
  final sections = <String>[];

  final style = <String>[
    '# How you text',
    if (hs.splitBubbles)
      'Split chat bubbles with newlines, keeping code/tables/lists intact. No timing tags.'
    else
      'Write a single bubble.',
    'Keep replies conversational, not essays. Never echo history [m:...] tags.',
    'Only prefix a bubble with [reply:id] when replying to a non-latest message.',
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
      'Send an inline sticker on its own line: `[sticker: mood]`. '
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

import 'dart:io';

import '../../conversation/message_files.dart';
import '../../conversation/reply_tool.dart';
import '../../models.dart';
import '../sticker_lib.dart';
import 'companion_tool_context.dart';

/// Message editing, recall/typo, quoting and sticker-library tools.
List<HTool> companionChatTools(CompanionToolContext ctx) {
  final c = ctx.chat;
  final env = ctx.env;
  final hh = ctx.hub;
  final hs = ctx.settings;
  final st = ctx.state;
  final tools = <HTool>[
    HTool(
      'pin_message',
      'Pin or unpin a message.',
      {'message_id': p('string', 'id'), 'pinned': p('boolean', 'true to pin')},
      (a) async {
        final m = ctx.findMsg(c, strArg(a, 'message_id'));
        if (m == null) return 'Error: message not found.';
        ctx.pinMessage(c, m, a['pinned'] != false);
        return 'Done.';
      },
      required: ['message_id'],
    ),
    HTool(
      'edit_message',
      'Edit one of your own earlier messages. It shows as edited.',
      {'message_id': p('string', 'id'), 'text': p('string', 'new text')},
      (a) async {
        final m = ctx.findMsg(c, strArg(a, 'message_id'));
        if (m == null || m.out) return 'Error: that is not one of your messages.';
        ctx.editMessage(c, m, strArg(a, 'text'));
        return 'Edited.';
      },
      required: ['message_id', 'text'],
    ),
    HTool(
      'quote_message',
      'Quote an earlier message in your next bubble.',
      {'message_id': p('string', 'id')},
      (a) async {
        final m = ctx.findMsg(c, strArg(a, 'message_id'));
        if (m == null) return 'Error: message not found.';
        env.quote = m.id;
        return 'The next bubble will quote it.';
      },
      required: ['message_id'],
    ),
    HTool(
      'send_sticker',
      'Send a sticker from the library. Give an id, or an emotion/context word and one is chosen for you. Only send one that genuinely fits this exact moment; when in doubt, send text instead of forcing a sticker. You can see image stickers the user sends, so you know what the library ones look like once they have appeared in the chat.',
      {
        'id': p('string', 'sticker id from the catalogue'),
        'emotion': p('string', 'emotion or context words, e.g. 无语, 笑死, 敷衍'),
      },
      (a) async {
        if (!hs.stickerOnly && env.textSent == 0) {
          return 'Error: the user does not allow sticker-only replies, write some text first.';
        }
        var sticker = hh.stickers.byId(strArg(a, 'id'));
        sticker ??= hh.stickers.pick(strArg(a, 'emotion'), mood: st.mood, rng: env.rng);
        if (sticker == null) return 'Error: no sticker matches.';
        final m = await ctx.sendNow(
          '',
          kind: MsgKind.sticker,
          data: {
            'emoji': sticker.kind == StickerKind.emoji ? sticker.value : '',
            'sid': sticker.id,
            'path': sticker.kind == StickerKind.emoji ? '' : sticker.value,
            'gif': sticker.kind == StickerKind.gif,
            'thumb': sticker.thumb,
          },
        );
        if (m == null) return 'Interrupted.';
        hh.stickers.markUsed(sticker.id);
        hh.changed();
        return 'Sent sticker ${sticker.id} (${sticker.emotion}).';
      },
    ),
  ];

  if (hs.aiSaveSticker) {
    tools.add(HTool(
      'save_sticker',
      'Save a sticker or meme image the user sent into your library, with an emotion and tags. Only save ones a human would actually reuse; skip bland or context-bound images. You must have SEEN the image (vision) to save it: say in desc what it actually depicts.',
      {
        'message_id': p('string', 'id of the message carrying the sticker or image'),
        'emotion': p('string', 'one word such as 笑死, 无语, 敷衍'),
        'tags': arr('search tags'),
        'desc': p('string', 'one sentence: what the image actually shows and why it is funny or fitting'),
        'name': p('string', 'optional short name'),
      },
      (a) async {
        final m = ctx.findMsg(c, strArg(a, 'message_id'));
        if (m == null) return 'Error: message not found.';
        final tags = [for (final t in (a['tags'] as List? ?? const [])) '$t'];
        final isEmoji = m.kind == MsgKind.sticker && '${m.data['emoji'] ?? ''}'.isNotEmpty;
        if (!isEmoji) {
          if (!ctx.canSeeImages(c)) {
            return 'Error: your current model cannot see images, so you would be saving something you do not understand. Ask the user what it means, or save it once a vision model is on the chain.';
          }
          if (hh.stickers.items.length >= 150) {
            return 'Error: the sticker library is full (150). Do not save more until the user removes some.';
          }
        }
        final desc = strArg(a, 'desc');
        if (!isEmoji && desc.isEmpty) {
          return 'Error: describe what the image shows in desc first, so future you knows why it is saved.';
        }
        final name = strArg(a, 'name').isNotEmpty ? strArg(a, 'name') : desc;
        if (m.kind == MsgKind.sticker) {
          final emoji = '${m.data['emoji'] ?? ''}';
          final path = '${m.data['path'] ?? ''}';
          final sticker = hh.stickers.add(
            kind: emoji.isNotEmpty
                ? StickerKind.emoji
                : (m.data['gif'] == true ? StickerKind.gif : StickerKind.image),
            value: emoji.isNotEmpty ? emoji : path,
            name: name,
            tags: tags,
            emotion: strArg(a, 'emotion'),
            source: 'ai',
            thumb: '${m.data['thumb'] ?? ''}',
          );
          hh.changed();
          return 'Saved as ${sticker.id}.';
        }
        final path = m.data['path'] as String?;
        if (m.kind == MsgKind.photo && path != null && path.isNotEmpty) {
          var keep = path;
          var thumb = '';
          try {
            final f = await chatDocumentFile('stickers', 'meme.jpg');
            await File(path).copy(f.path);
            keep = f.path;
            final t = await chatDocumentFile('stickers_thumbs', 'thumb.png');
            thumb = await makeStickerThumb(f.path, t.path) ?? '';
          } catch (_) {}
          final sticker = hh.stickers.add(
            kind: StickerKind.image,
            value: keep,
            name: name,
            tags: tags,
            emotion: strArg(a, 'emotion'),
            source: 'ai',
            thumb: thumb,
          );
          hh.changed();
          return 'Saved as ${sticker.id}.';
        }
        return 'Error: that message has no image or sticker.';
      },
      required: ['message_id', 'emotion', 'desc'],
    ));
  }

  if (hs.recall) {
    tools.addAll([
      HTool(
        'recall_message',
        'Recall (withdraw) one of your already delivered messages from the last ${hs.recallWindowSec} seconds. The keyword is matched fuzzily. delay_ms waits first, use it after send_typo.',
        {
          'keyword': p('string', 'a few words of the message'),
          'delay_ms': p('integer', 'wait this long before recalling, max 8000'),
        },
        (a) async {
          await env.flush();
          final delay = intArg(a, 'delay_ms', 0).clamp(0, 8000);
          if (delay > 0) await ctx.sleep(delay);
          if (env.run.cancelled) return 'Interrupted.';
          final result = ctx.recallMessage(c, strArg(a, 'keyword'));
          hh.changed();
          return result;
        },
        required: ['keyword'],
      ),
      HTool(
        'send_typo',
        'Send a message that contains a deliberate typo. Afterwards call recall_message on it and send the corrected text.',
        {'text': p('string', 'the text including the wrong characters')},
        (a) async {
          final m = await ctx.sendNow(strArg(a, 'text'));
          if (m == null) return 'Interrupted.';
          m.data['typo'] = true;
          env.textSent++;
          return 'Sent as #${m.id.length <= 6 ? m.id : m.id.substring(m.id.length - 6)}. Now call recall_message with a few of its words (delay_ms 1500-3000), then send the corrected version.';
        },
        required: ['text'],
      ),
    ]);
  }
  return tools;
}

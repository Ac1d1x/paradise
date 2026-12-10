import 'dart:io';

import '../../conversation/message_files.dart';
import '../../conversation/reply_tool.dart';
import '../../models.dart';
import '../human_models.dart';
import '../sticker_lib.dart';
import 'companion_tool_context.dart';

/// One `chat_action` tool for everything that acts on the conversation:
/// quoting, stickers, state, recall and saving a sticker.
///
/// The action enum is trimmed by the user's switches: `recall` disappears when
/// recall is off, `save_sticker` when saving is off. Nothing is left mounted
/// that could only answer "the user disabled this".
List<HTool> companionChatTools(CompanionToolContext ctx) {
  final hs = ctx.settings;
  final actions = [
    'quote',
    'send_sticker',
    'set_status',
    if (hs.aiSaveSticker) 'save_sticker',
    if (hs.recall) 'recall',
  ];

  return [
    HTool(
      'chat_action',
      'Act on the chat. quote marks an earlier message so your next bubble '
          'replies to it, send_sticker sends one from the library, set_status '
          'changes your presence.'
          '${hs.recall ? ' recall withdraws one of your already delivered bubbles.' : ''}'
          '${hs.aiSaveSticker ? ' save_sticker keeps an image the user sent.' : ''}',
      {
        'action': p('string', 'What to do.', values: actions),
        'message_id': p('string', 'Message id, for quote or save_sticker.'),
        'sticker_id': p('string', 'Sticker id from the catalogue.'),
        'emotion': p('string',
            'Emotion or context words, for send_sticker or save_sticker.'),
        'status': p('string', 'Presence, for set_status.',
            values: ['online', 'away', 'dnd', 'read_no_reply']),
        'keyword': p('string',
            'A few words of the message, for recall.'),
        'delay_ms': p('integer',
            'Wait before recalling, max 8000, for recall.'),
        'tags': arr('Search tags, for save_sticker.'),
        'desc': p('string',
            'What the image actually shows, for save_sticker.'),
        'name': p('string', 'Optional short name, for save_sticker.'),
      },
      (a) async {
        switch (strArg(a, 'action')) {
          case 'quote':
            return _quote(ctx, a);
          case 'send_sticker':
            return _sendSticker(ctx, a);
          case 'set_status':
            return _setStatus(ctx, a);
          case 'save_sticker':
            return _saveSticker(ctx, a);
          case 'recall':
            return _recall(ctx, a);
          default:
            return 'Error: action must be one of ${actions.join(', ')}.';
        }
      },
      required: ['action'],
    ),
  ];
}

String _quote(CompanionToolContext ctx, Map<String, dynamic> args) {
  final message = ctx.findMsg(ctx.chat, strArg(args, 'message_id'));
  if (message == null) return 'Error: message not found.';
  ctx.env.quote = message.id;
  return 'The next bubble will quote it.';
}

Future<String> _sendSticker(
    CompanionToolContext ctx, Map<String, dynamic> args) async {
  final hs = ctx.settings;
  if (!hs.stickerOnly && ctx.env.textSent == 0) {
    return 'Error: the user does not allow sticker-only replies, write some '
        'text first.';
  }
  final stickers = ctx.hub.stickers;
  var sticker = stickers.byId(strArg(args, 'sticker_id'));
  sticker ??= stickers.pick(strArg(args, 'emotion'), rng: ctx.env.rng);
  if (sticker == null) return 'Error: no sticker matches.';
  final message = await ctx.sendNow(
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
  if (message == null) return 'Interrupted.';
  stickers.markUsed(sticker.id);
  ctx.hub.changed();
  return 'Sent sticker ${sticker.id} (${sticker.emotion}).';
}

String _setStatus(CompanionToolContext ctx, Map<String, dynamic> args) {
  final state = ctx.state;
  if (args.containsKey('status')) {
    final status = statusFrom(strArg(args, 'status', 'online'));
    state.status = status == StatusKind.typing ? StatusKind.online : status;
  }
  if (ctx.settings.stageMode == StageMode.milestone) {
    state.evaluateStage(ctx.nowMs);
  }
  ctx.chat.touch();
  return 'Status is now ${statusWire(state.status)}.';
}

Future<String> _saveSticker(
    CompanionToolContext ctx, Map<String, dynamic> args) async {
  final message = ctx.findMsg(ctx.chat, strArg(args, 'message_id'));
  if (message == null) return 'Error: message not found.';
  final hub = ctx.hub;
  final tags = [for (final tag in (args['tags'] as List? ?? const [])) '$tag'];
  final isEmoji =
      message.kind == MsgKind.sticker && '${message.data['emoji'] ?? ''}'.isNotEmpty;
  if (!isEmoji) {
    if (!ctx.canSeeImages(ctx.chat)) {
      return 'Error: your current model cannot see images, so you would be '
          'saving something you do not understand. Ask the user what it means, '
          'or save it once a vision model is on the chain.';
    }
    if (hub.stickers.items.length >= 150) {
      return 'Error: the sticker library is full (150). Do not save more until '
          'the user removes some.';
    }
  }
  final desc = strArg(args, 'desc');
  if (!isEmoji && desc.isEmpty) {
    return 'Error: describe what the image shows in desc first, so future you '
        'knows why it is saved.';
  }
  final name = strArg(args, 'name').isNotEmpty
      ? strArg(args, 'name')
      : (desc.isEmpty ? strArg(args, 'emotion') : desc);
  final emotion = strArg(args, 'emotion');
  if (message.kind == MsgKind.sticker) {
    final emoji = '${message.data['emoji'] ?? ''}';
    final path = '${message.data['path'] ?? ''}';
    final sticker = hub.stickers.add(
      kind: emoji.isNotEmpty
          ? StickerKind.emoji
          : (message.data['gif'] == true ? StickerKind.gif : StickerKind.image),
      value: emoji.isNotEmpty ? emoji : path,
      name: name,
      tags: tags,
      emotion: emotion,
      source: 'ai',
      thumb: '${message.data['thumb'] ?? ''}',
    );
    hub.changed();
    return 'Saved as ${sticker.id}.';
  }
  final path = message.data['path'] as String?;
  if (message.kind != MsgKind.photo || path == null || path.isEmpty) {
    return 'Error: that message has no image or sticker.';
  }
  var keep = path;
  var thumb = '';
  try {
    final copied = await chatDocumentFile('stickers', 'meme.jpg');
    await File(path).copy(copied.path);
    keep = copied.path;
    final target = await chatDocumentFile('stickers_thumbs', 'thumb.png');
    thumb = await makeStickerThumb(copied.path, target.path) ?? '';
  } catch (_) {}
  final sticker = hub.stickers.add(
    kind: StickerKind.image,
    value: keep,
    name: name,
    tags: tags,
    emotion: emotion,
    source: 'ai',
    thumb: thumb,
  );
  hub.changed();
  return 'Saved as ${sticker.id}.';
}

Future<String> _recall(
    CompanionToolContext ctx, Map<String, dynamic> args) async {
  await ctx.env.flush();
  final delay = intArg(args, 'delay_ms', 0).clamp(0, 8000);
  if (delay > 0) await ctx.sleep(delay);
  if (ctx.env.run.cancelled) return 'Interrupted.';
  final result = ctx.recallMessage(ctx.chat, strArg(args, 'keyword'));
  ctx.hub.changed();
  return result;
}

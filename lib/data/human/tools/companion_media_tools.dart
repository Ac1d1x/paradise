import 'package:http/http.dart' as http;

import '../../conversation/message_files.dart';
import '../../conversation/reply_tool.dart';
import '../../models.dart';
import '../tikz_guard.dart';
import 'companion_tool_context.dart';

/// Image, video, file, SVG, HTML, LaTeX and pretend-transfer tools.
List<HTool> companionMediaTools(CompanionToolContext ctx) {
  final chat = ctx.chat;
  final hub = ctx.hub;
  final tools = <HTool>[
    HTool(
      'send_image',
      'Send a picture from an https url with an optional caption.',
      {'url': p('string', 'image url'), 'caption': p('string', 'caption')},
      (a) async {
        final res = await http
            .get(Uri.parse(strArg(a, 'url')))
            .timeout(const Duration(seconds: 25));
        if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
          return 'Error: could not download the image (${res.statusCode}).';
        }
        final f = await chatDocumentFile('ai_images', 'image.jpg');
        await f.writeAsBytes(res.bodyBytes);
        final m = await ctx.sendNow(
          strArg(a, 'caption'),
          kind: MsgKind.photo,
          data: {
            'path': f.path,
            'name': 'image.jpg',
            'size': res.bodyBytes.length,
          },
        );
        return m == null ? 'Interrupted.' : 'Image sent.';
      },
      required: ['url'],
    ),
    HTool(
      'send_video',
      'Send a video clip from an https url with an optional caption. Keep it short; clips up to 15 MB play inline, larger ones still send but the user has to download them.',
      {'url': p('string', 'video url, mp4 or webm'), 'caption': p('string', 'caption')},
      (a) async {
        final res = await http
            .get(Uri.parse(strArg(a, 'url')))
            .timeout(const Duration(seconds: 60));
        if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
          return 'Error: could not download the video (${res.statusCode}).';
        }
        if (res.bodyBytes.length > 64 * 1024 * 1024) {
          return 'Error: the clip is over 64 MB, too large to send.';
        }
        final name = strArg(a, 'url').split('?').first.split('/').last;
        final f = await chatDocumentFile('ai_videos', name.isEmpty ? 'clip.mp4' : name);
        await f.writeAsBytes(res.bodyBytes);
        final m = await ctx.sendNow(
          strArg(a, 'caption'),
          kind: MsgKind.video,
          data: {
            'path': f.path,
            'name': f.path.split('/').last,
            'size': res.bodyBytes.length,
            'duration': 0,
          },
        );
        return m == null ? 'Interrupted.' : 'Video sent.';
      },
      required: ['url'],
    ),
    HTool(
      'send_file',
      'Create a text file with the given content and send it to the user as a file card they can tap to preview. Use this to share code, a note, or a standalone .html / .svg document, which the user can render directly.',
      {
        'name': p('string', 'file name with extension, e.g. sketch.html or plot.svg'),
        'content': p('string', 'file content'),
        'caption': p('string', 'caption'),
      },
      (a) async {
        final f = await chatDocumentFile('ai_files', strArg(a, 'name', 'note.txt'));
        await f.writeAsString(strArg(a, 'content'));
        final m = await ctx.sendNow(
          strArg(a, 'caption'),
          kind: MsgKind.file,
          data: {
            'path': f.path,
            'name': strArg(a, 'name', 'note.txt'),
            'size': f.lengthSync(),
          },
        );
        return m == null ? 'Interrupted.' : 'File sent.';
      },
      required: ['name', 'content'],
    ),
    HTool(
      'send_svg',
      'Draw a small vector picture and send it as an image card. Supply raw svg markup (the whole <svg>...</svg> document) with an optional caption.',
      {'svg': p('string', 'complete svg markup'), 'caption': p('string', 'caption')},
      (a) async {
        final svg = strArg(a, 'svg').trim();
        if (!svg.startsWith('<')) return 'Error: that does not look like svg markup.';
        final f = await chatDocumentFile('ai_images', 'picture.svg');
        await f.writeAsString(svg);
        final m = await ctx.sendNow(
          strArg(a, 'caption'),
          kind: MsgKind.photo,
          data: {
            'path': f.path,
            'name': 'picture.svg',
            'size': f.lengthSync(),
            'svg': true,
          },
        );
        return m == null ? 'Interrupted.' : 'Picture sent.';
      },
      required: ['svg'],
    ),
    HTool(
      'send_html',
      'Render an html document directly in the chat as a flat full width card, no bubble around it. Use it for a tiny UI mockup, a styled page, a table, or anything css can lay out. The page is sandboxed and offline, it cannot fetch the network; keep everything inline. Plain text belongs in a normal message, not here.',
      {
        'html': p('string', 'a complete html document or a body fragment'),
        'align': p('string', 'horizontal placement on the card: left, center (default) or right', values: ['left', 'center', 'right']),
      },
      (a) async {
        final html = strArg(a, 'html').trim();
        if (!html.startsWith('<')) return 'Error: that does not look like html markup.';
        final m = await ctx.sendNow(
          '',
          kind: MsgKind.html,
          data: {'source': html, 'align': strArg(a, 'align')},
        );
        return m == null ? 'Interrupted.' : 'Rendered.';
      },
      required: ['html'],
    ),
    HTool(
      'send_latex',
      'Render LaTeX MATH directly in the chat as a flat full width card, no bubble around it: formulas, fractions, matrices, aligned blocks, \\colorbox, \\rule. This is math only — it is NOT TikZ. Never put \\begin{tikzpicture}, \\draw, \\node, \\fill, \\foreach or any drawing code here; those cannot be parsed and will be rejected. Use send_svg for vector graphics and charts or send_html for complex layouts and Canvas drawings. A formula that fails to parse shows a small notice and the failure is reported back to you. Plain text belongs in a normal message, not here.',
      {
        'latex': p('string', 'LaTeX math source, e.g. E = mc^2 or \\begin{aligned}...'),
        'align': p('string', 'horizontal placement on the card: left, center (default) or right', values: ['left', 'center', 'right']),
      },
      (a) async {
        final tex = strArg(a, 'latex').trim();
        if (tex.isEmpty) return 'Error: the latex source is empty.';
        if (looksLikeTikz(tex)) {
          return 'Error: send_latex renders math only and cannot parse TikZ drawing code (tikzpicture/\\draw/\\node/\\foreach). '
              'No card was sent. Redraw the same figure with send_svg or send_html.';
        }
        final m = await ctx.sendNow(
          '',
          kind: MsgKind.latex,
          data: {'source': tex, 'align': strArg(a, 'align')},
        );
        return m == null ? 'Interrupted.' : 'Rendered.';
      },
      required: ['latex'],
    ),
  ];

  if (hub.settings.wallet) {
    tools.add(HTool(
      'send_transfer',
      'Send the user a pretend transfer or red packet (not real money). The user taps to accept.',
      {
        'amount': p('number', 'amount, e.g. 52.0'),
        'note': p('string', 'message on the transfer'),
        'kind': p('string', 'transfer or redpacket', values: ['transfer', 'redpacket']),
      },
      (a) async {
        final kind = strArg(a, 'kind') == 'redpacket' ? 'redpacket' : 'transfer';
        final tx = hub.wallet.offer(
          chatId: chat.id,
          amount: numArg(a, 'amount', 1),
          title: strArg(a, 'note'),
          kind: kind,
        );
        final m = await ctx.sendNow(
          strArg(a, 'note'),
          kind: MsgKind.transfer,
          data: {
            'amount': tx.amount,
            'note': strArg(a, 'note'),
            'kind': kind,
            'txId': tx.id,
            'status': 'pending',
          },
        );
        hub.changed();
        return m == null ? 'Interrupted.' : 'Sent ${tx.amount}, waiting for the user to accept.';
      },
      required: ['amount'],
    ));
  }
  return tools;
}

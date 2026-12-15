import 'dart:convert';
import 'dart:typed_data';

import '../models.dart';
import 'message_files.dart';
import 'reply_tool.dart';

typedef CardSend = Future<Msg?> Function(
  String text, {
  MsgKind kind,
  Map<String, dynamic>? data,
});

/// Reads one model path inside the caller's sandbox. The callback owns the
/// containment check; the card tool never touches a host path itself.
typedef CardReadBytes = Future<Uint8List> Function(String path);

/// Offers a pretend wallet transfer and returns the transaction id and amount.
typedef CardTransfer = Future<({String id, double amount})> Function({
  required double amount,
  required String note,
  required String kind,
});

final _tikzRe = RegExp(
  r'\\begin\s*\{tikz(?:picture)?\}|\\end\s*\{tikz(?:picture)?\}|\\begin\s*\{axis\}|'
  r'\\draw\b|\\filldraw\b|\\fill\b|\\node\b|\\path\b|\\coordinate\b|\\foreach\b|\\addplot\b',
);

/// Catches TikZ drawing commands before KaTeX fails on them.
bool looksLikeTikz(String src) => _tikzRe.hasMatch(src);

/// One rich-content card shared by all reply modes.
///
/// `image` and `path` only appear when the caller actually provides a sandbox
/// file reader (`readBytes != null`), and `transfer` only when enabled.
HTool sendCardTool({
  required CardSend send,
  CardReadBytes? readBytes,
  CardTransfer? transfer,
}) {
  final kinds = <String>['html', 'svg', 'latex', 'file'];
  if (readBytes != null) kinds.add('image');
  if (transfer != null) kinds.add('transfer');
  final description = [
    'Send one rich card into the chat. Use kind html for a sandboxed page,',
    'svg for a vector drawing, latex for math, file for a text document,',
    if (readBytes != null) 'image for a picture read from a workspace path,',
    if (transfer != null)
      'transfer for a pretend transfer or red packet card.',
    'Never invent a network image or video url: a card comes from text you',
    if (readBytes != null)
      'write or a workspace file you actually read.'
    else
      'write yourself.',
  ].join(' ');

  return HTool(
    'send_card',
    description,
    {
      'kind': {
        'type': 'string',
        'description': 'What the card renders.',
        'enum': kinds,
      },
      'content': {
        'type': 'string',
        'description': readBytes != null
            ? 'Markup, LaTeX source or file body. Not used with path.'
            : 'Markup, LaTeX source or file body.',
      },
      if (readBytes != null)
        'path': {
          'type': 'string',
          'description': 'Workspace path to read for kind file or image.',
        },
      'name': {
        'type': 'string',
        'description': 'File or image name with its extension.',
      },
      'caption': {
        'type': 'string',
        'description': 'Short line shown with the card.',
      },
      'align': {
        'type': 'string',
        'description': 'Horizontal placement for html and latex cards.',
        'enum': ['left', 'center', 'right'],
      },
      if (transfer != null) ...{
        'amount': {
          'type': 'number',
          'description': 'Amount to offer, for kind transfer only.',
        },
        'note': {
          'type': 'string',
          'description': 'Message shown on the transfer.',
        },
        'transfer_kind': {
          'type': 'string',
          'description': 'transfer or redpacket.',
          'enum': ['transfer', 'redpacket'],
        },
      },
    },
    (args) async {
      final kind = _str(args, 'kind').toLowerCase();
      if (!kinds.contains(kind)) {
        return 'Error: kind must be one of ${kinds.join(', ')}.';
      }
      final caption = _str(args, 'caption');
      final align = _str(args, 'align');
      return switch (kind) {
        'html' => _sendMarkupCard(
            send,
            MsgKind.html,
            _str(args, 'content'),
            align,
            'html',
          ),
        'svg' => _sendMarkupCard(
            send,
            MsgKind.photo,
            _str(args, 'content'),
            '',
            'svg',
            caption: caption,
          ),
        'latex' => _sendLatexCard(send, _str(args, 'content'), align),
        'file' => await _sendFileCard(send, args, readBytes),
        'image' => await _sendImageCard(send, args, readBytes),
        'transfer' => await _sendTransfer(send, args, transfer!),
        _ => 'Error: unsupported card kind.',
      };
    },
    required: ['kind'],
  );
}

Future<String> _sendMarkupCard(
  CardSend send,
  MsgKind kind,
  String content,
  String align,
  String label, {
  String caption = '',
}) async {
  final markup = content.trim();
  if (markup.isEmpty) return 'Error: $label content is empty.';
  if (!markup.startsWith('<')) {
    return 'Error: that does not look like $label markup.';
  }
  final data = <String, dynamic>{
    'source': markup,
    if (align.isNotEmpty) 'align': align,
    if (kind == MsgKind.photo) 'svg': true,
  };
  final message = await send(kind == MsgKind.photo ? caption : '',
      kind: kind, data: data);
  return message == null ? 'Interrupted.' : 'Card sent.';
}

Future<String> _sendLatexCard(
  CardSend send,
  String source,
  String align,
) async {
  final latex = source.trim();
  if (latex.isEmpty) return 'Error: the latex source is empty.';
  if (looksLikeTikz(latex)) {
    return 'Error: send_card renders math only and cannot parse TikZ drawing '
        'code (tikzpicture, \\draw, \\node, \\foreach). No card was sent. '
        'Redraw the figure with kind svg or html.';
  }
  final message = await send('', kind: MsgKind.latex, data: {
    'source': latex,
    if (align.isNotEmpty) 'align': align,
  });
  return message == null ? 'Interrupted.' : 'Card sent.';
}

Future<String> _sendFileCard(
  CardSend send,
  Map<String, dynamic> args,
  CardReadBytes? readBytes,
) async {
  final path = _str(args, 'path').trim();
  final name = _str(args, 'name').trim();
  final caption = _str(args, 'caption');
  final Uint8List bytes;
  final String fileName;
  if (path.isNotEmpty) {
    if (readBytes == null) {
      return 'Error: reading workspace paths is not available in this mode.';
    }
    try {
      bytes = await readBytes(path);
    } catch (error) {
      return 'Error: cannot read "$path" ($error).';
    }
    fileName = name.isEmpty ? _basename(path, 'note.txt') : name;
  } else {
    final content = _str(args, 'content');
    if (content.isEmpty) {
      return 'Error: file content or path is required.';
    }
    bytes = Uint8List.fromList(utf8.encode(content));
    fileName = name.isEmpty ? 'note.txt' : name;
  }
  final file = await chatDocumentFile('ai_files', fileName);
  await file.writeAsBytes(bytes);
  final message = await send(caption, kind: MsgKind.file, data: {
    'path': file.path,
    'name': fileName,
    'size': bytes.length,
  });
  return message == null ? 'Interrupted.' : 'File sent.';
}

Future<String> _sendImageCard(
  CardSend send,
  Map<String, dynamic> args,
  CardReadBytes? readBytes,
) async {
  final path = _str(args, 'path').trim();
  if (path.isEmpty) {
    return 'Error: kind image needs a workspace path. This tool never guesses '
        'a network image url.';
  }
  if (readBytes == null) {
    return 'Error: reading workspace paths is not available in this mode.';
  }
  final Uint8List bytes;
  try {
    bytes = await readBytes(path);
  } catch (error) {
    return 'Error: cannot read "$path" ($error).';
  }
  final provided = _str(args, 'name').trim();
  final name = provided.isEmpty ? _basename(path, 'image.png') : provided;
  final svg = _extension(name) == 'svg';
  final file = await chatDocumentFile('ai_images', name);
  await file.writeAsBytes(bytes);
  final message = await send(_str(args, 'caption'), kind: MsgKind.photo, data: {
    'path': file.path,
    'name': name,
    'size': bytes.length,
    if (svg) 'svg': true,
  });
  return message == null ? 'Interrupted.' : 'Image sent.';
}

Future<String> _sendTransfer(
  CardSend send,
  Map<String, dynamic> args,
  CardTransfer transfer,
) async {
  final amount = _num(args, 'amount', 1);
  final note = _str(args, 'note');
  final kind = _str(args, 'transfer_kind') == 'redpacket'
      ? 'redpacket'
      : 'transfer';
  final tx = await transfer(amount: amount, note: note, kind: kind);
  final message = await send(note, kind: MsgKind.transfer, data: {
    'amount': tx.amount,
    'note': note,
    'kind': kind,
    'txId': tx.id,
    'status': 'pending',
  });
  return message == null
      ? 'Interrupted.'
      : 'Sent ${tx.amount}, waiting for the user to accept.';
}

String _str(Map<String, dynamic> args, String key, [String fallback = '']) =>
    (args[key] ?? fallback).toString();

double _num(Map<String, dynamic> args, String key, double fallback) =>
    args[key] is num
        ? (args[key] as num).toDouble()
        : (double.tryParse('${args[key] ?? ''}') ?? fallback);

String _basename(String path, String fallback) {
  final trimmed = path.replaceAll('\\', '/');
  final name = trimmed.split('/').last.trim();
  return name.isEmpty ? fallback : name;
}

String _extension(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}

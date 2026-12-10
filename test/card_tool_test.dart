import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/card_tool.dart';
import 'package:paradise/data/models.dart';

import 'fake_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<({String text, MsgKind kind, Map<String, dynamic>? data})> sent;

  CardSend capture() => (text, {kind = MsgKind.text, data}) async {
        sent.add((text: text, kind: kind, data: data));
        return Msg(id: '${sent.length}', out: false, text: text, time: 0);
      };

  setUp(() {
    sent = [];
  });

  test('html and svg cards keep the old card shapes', () async {
    final tool = sendCardTool(send: capture());
    expect(await tool.run({
      'kind': 'html',
      'content': '<b>hi</b>',
      'align': 'right',
    }), 'Card sent.');
    expect(sent.last.kind, MsgKind.html);
    expect(sent.last.data!['source'], '<b>hi</b>');
    expect(sent.last.data!['align'], 'right');

    expect(await tool.run({
      'kind': 'svg',
      'content': '<svg></svg>',
      'caption': 'a picture',
    }), 'Card sent.');
    expect(sent.last.kind, MsgKind.photo);
    expect(sent.last.text, 'a picture');
    expect(sent.last.data!['svg'], true);
  });

  test('a latex card rejects TikZ and never sends', () async {
    final tool = sendCardTool(send: capture());
    final error = await tool.run({
      'kind': 'latex',
      'content': r'\\draw (0,0) -- (1,1);',
    });
    expect(error, contains('cannot parse TikZ'));
    expect(sent, isEmpty);
    expect(await tool.run({
      'kind': 'latex',
      'content': r'E = mc^2',
    }), 'Card sent.');
    expect(sent.single.kind, MsgKind.latex);
  });

  test('a file made from content is written and sent', () async {
    final dir = await useTempDocsDir('card_tool_file');
    addTearDown(() => dir.delete(recursive: true));
    final tool = sendCardTool(send: capture());
    expect(await tool.run({
      'kind': 'file',
      'name': 'notes.md',
      'content': '# 你好',
      'caption': 'read this',
    }), 'File sent.');
    final data = sent.single.data!;
    expect(sent.single.kind, MsgKind.file);
    expect(data['name'], 'notes.md');
    expect(await File(data['path'] as String).readAsString(), '# 你好');
  });

  test('path cards read bytes through the injected sandbox reader', () async {
    final dir = await useTempDocsDir('card_tool_path');
    addTearDown(() => dir.delete(recursive: true));
    final reads = <String>[];
    final tool = sendCardTool(
      send: capture(),
      readBytes: (path) async {
        reads.add(path);
        return Uint8List.fromList([60, 115, 118, 103, 62]);
      },
    );
    expect(await tool.run({
      'kind': 'image',
      'path': 'outputs/diagram.svg',
    }), 'Image sent.');
    expect(reads, ['outputs/diagram.svg']);
    final data = sent.single.data!;
    expect(sent.single.kind, MsgKind.photo);
    expect(data['name'], 'diagram.svg');
    expect(data['svg'], true);

    expect(await tool.run({
      'kind': 'file',
      'path': 'outputs/report.txt',
    }), 'File sent.');
    expect(sent.last.kind, MsgKind.file);
    expect(sent.last.data!['name'], 'report.txt');
  });

  test('image without a path never guesses a url', () async {
    final tool = sendCardTool(
      send: capture(),
      readBytes: (_) async => Uint8List(0),
    );
    final error = await tool.run({'kind': 'image', 'path': ''});
    expect(error, contains('never guesses'));
    expect(sent, isEmpty);
  });

  test('transfer only exists when the wallet callback is injected', () async {
    final plain = sendCardTool(send: capture());
    expect(plain.props['kind']['enum'], ['html', 'svg', 'latex', 'file']);

    final offers = <({double amount, String note, String kind})>[];
    final tool = sendCardTool(
      send: capture(),
      transfer: ({required amount, required note, required kind}) async {
        offers.add((amount: amount, note: note, kind: kind));
        return (id: 'tx1', amount: amount);
      },
    );
    expect(tool.props['kind']['enum'],
        ['html', 'svg', 'latex', 'file', 'transfer']);
    expect(await tool.run({
      'kind': 'transfer',
      'amount': 52,
      'note': 'tea',
      'transfer_kind': 'redpacket',
    }), 'Sent 52.0, waiting for the user to accept.');
    expect(offers.single.kind, 'redpacket');
    expect(sent.single.kind, MsgKind.transfer);
    expect(sent.single.data!['txId'], 'tx1');
  });
}

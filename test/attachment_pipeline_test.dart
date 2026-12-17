import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai/wire.dart';
import 'package:paradise/data/conversation/conversation_history.dart';
import 'package:paradise/data/file_text.dart';
import 'package:paradise/data/image_attachment.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/workspace/app_dirs.dart';
import 'package:paradise/data/ai/tokenizer.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'fake_paths.dart';

Uint8List _zip(Map<String, String> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<String> _file(String name, List<int> bytes) async {
  final file = File(
      '${Directory.systemTemp.path}/attachment_${DateTime.now().microsecondsSinceEpoch}_$name');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

void main() {
  test('extracts text in document, workbook, presentation, and EPUB order',
      () async {
    final docx = await _file(
        'sample.docx',
        _zip({
          'word/document.xml':
              '<w:document><w:p><w:r><w:t>First paragraph</w:t></w:r></w:p><w:p><w:r><w:t>Second paragraph</w:t></w:r></w:p></w:document>'
        }));
    final xlsx = await _file(
        'sample.xlsx',
        _zip({
          'xl/sharedStrings.xml':
              '<sst><si><t>Label</t></si><si><t>Value</t></si></sst>',
          'xl/worksheets/sheet1.xml':
              '<worksheet><sheetData><row><c t="s"><v>0</v></c><c t="s"><v>1</v></c></row></sheetData></worksheet>',
        }));
    final pptx = await _file(
        'sample.pptx',
        _zip({
          'ppt/slides/slide2.xml': '<p:sld><a:t>Second slide</a:t></p:sld>',
          'ppt/slides/slide1.xml': '<p:sld><a:t>First slide</a:t></p:sld>',
        }));
    final epub = await _file(
        'sample.epub',
        _zip({
          'META-INF/container.xml':
              '<container><rootfile full-path="OPS/book.opf"/></container>',
          'OPS/book.opf':
              '<package><manifest><item id="one" href="one.xhtml"/><item id="two" href="two.xhtml"/></manifest><spine><itemref idref="two"/><itemref idref="one"/></spine></package>',
          'OPS/one.xhtml': '<html><body>Chapter one</body></html>',
          'OPS/two.xhtml': '<html><body>Chapter two</body></html>',
        }));
    addTearDown(() async {
      for (final path in [docx, xlsx, pptx, epub]) {
        await File(path).delete();
      }
    });
    expect(extractOfficeText(docx), contains('First paragraph'));
    expect(extractOfficeText(xlsx), contains('Label | Value'));
    expect(extractOfficeText(pptx), startsWith('First slide'));
    expect(extractOfficeText(epub), startsWith('Chapter two'));
    expect(sampleTextFile(docx, 40000), isNotNull);
  });

  test('rejects damaged packages and ZIP entries beyond expansion limits',
      () async {
    final damaged = await _file('broken.docx', [1, 2, 3, 4]);
    final expanded = 'x' * (8 * 1024 * 1024 + 1);
    final bomb =
        await _file('expanded.docx', _zip({'word/document.xml': expanded}));
    addTearDown(() async {
      await File(damaged).delete();
      await File(bomb).delete();
    });
    expect(extractOfficeText(damaged), isNull);
    expect(extractOfficeText(bomb), isNull);
  });

  test('rejects encrypted entries, bad XML and a forged uncompressed length',
      () async {
    final bytes = _zip({'word/document.xml': '<p><t>${'data' * 5000}</t></p>'});
    final directory =
        ByteData.sublistView(bytes).getUint32(bytes.length - 6, Endian.little);
    final encrypted = Uint8List.fromList(bytes);
    encrypted[directory + 8] |= 1;
    final forged = ByteData.sublistView(bytes);
    forged.setUint32(directory + 24, 8, Endian.little);
    forged.setUint32(22, 8, Endian.little);
    for (final invalid in [
      encrypted,
      bytes,
      _zip({'word/document.xml': '<p><t>broken</p>'})
    ]) {
      final path = await _file('invalid.docx', invalid);
      addTearDown(() => File(path).delete());
      expect(sampleTextFile(path, 40000), isNull);
    }
  });

  test('samples long extracted documents from the head and tail', () async {
    final body = 'head ${'x' * 45000} tail-marker';
    final path = await _file(
        'long.docx',
        _zip({
          'word/document.xml':
              '<w:document><w:p><w:t>$body</w:t></w:p></w:document>'
        }));
    addTearDown(() => File(path).delete());
    final sample = sampleTextFile(path, 40000)!;
    expect(sample.text, startsWith('head'));
    expect(sample.text, contains('tail-marker'));
    expect(sample.omittedChars, greaterThan(0));
  });

  test('a false JPEG suffix cannot label PNG or opaque bytes as JPEG',
      () async {
    final disguised = await _file(
        'pic.jpg', image.encodePng(image.Image(width: 8, height: 4)));
    addTearDown(() => File(disguised).delete());
    final normalized = (await normalizeImageAttachment(disguised))!;
    expect(normalized.mime, 'image/jpeg');
    expect(image.decodeJpg(normalized.bytes)!.width, 8);
    File(disguised)
        .writeAsBytesSync([0, 0, 0, 24, ...ascii.encode('ftypheic')]);
    expect(await normalizeImageAttachment(disguised), isNull);
  });

  test('normalizes BMP and oversized images to bounded JPEG bytes', () async {
    final bitmap = image.Image(width: 1800, height: 900);
    final path = await _file('oversized.bmp', image.encodeBmp(bitmap));
    addTearDown(() => File(path).delete());
    final safe = await normalizeImageAttachment(path);
    expect(safe, isNotNull);
    expect(safe!.mime, 'image/jpeg');
    expect(safe.converted, isTrue);
    expect(safe.bytes.length, lessThanOrEqualTo(imageAttachmentMaxBytes));
    final decoded = image.decodeImage(safe.bytes)!;
    expect(decoded.width, lessThanOrEqualTo(imageAttachmentMaxEdge));
    expect(decoded.height, lessThanOrEqualTo(imageAttachmentMaxEdge));
    final invalid = await _file('fake.png', utf8.encode('not an image'));
    addTearDown(() => File(invalid).delete());
    expect(await normalizeImageAttachment(invalid), isNull);
  });

  test('routes PDFs only through native protocol fields with honest fallback',
      () {
    const pdf = PdfPart('JVBERi0=', 'paper.pdf', 'PDF unavailable inline.');
    final turns = [
      ChatTurn('user', [const TextPart('[File: paper.pdf]'), pdf])
    ];
    final responses = responsesInput(turns).single['content'] as List;
    expect(responses.last, containsPair('type', 'input_file'));
    final anthropic = anthropicMessages(turns).single['content'] as List;
    expect(anthropic.last, containsPair('type', 'document'));
    final chat = openAiMessages('', turns).single['content'] as List;
    expect(chat.last['type'], 'file');
    expect(
        chat.last['file']['file_data'], 'data:application/pdf;base64,JVBERi0=');
  });

  test('selects image and PDF payloads for each concrete model route', () {
    const imagePart =
        ImagePart('image-data', 'image/png', fallback: 'image unavailable');
    const pdfPart = PdfPart('pdf-data', 'paper.pdf', 'PDF unavailable.');
    final turns = [
      ChatTurn('user', [imagePart, pdfPart])
    ];
    final capable = attachmentsForTarget(
      turns,
      const ModelCaps(vision: true, pdf: true),
    );
    expect(capable.single.content, [imagePart, pdfPart]);
    final textOnly = attachmentsForTarget(turns, const ModelCaps());
    expect(textOnly.single.content, [
      isA<TextPart>()
          .having((part) => part.text, 'image fallback', 'image unavailable'),
      isA<TextPart>()
          .having((part) => part.text, 'PDF fallback', 'PDF unavailable.'),
    ]);
    final tooLarge = attachmentsForTarget(
      [
        ChatTurn('user',
            [PdfPart('x' * (29 * 1024 * 1024), 'big.pdf', 'PDF unavailable.')])
      ],
      const ModelCaps(pdf: true),
    );
    expect(tooLarge.single.content.single, isA<TextPart>());
  });

  Future<List<ChatTurn>> history(List<Msg> messages,
          {String? workspace, ModelCaps caps = const ModelCaps()}) =>
      buildConversationTurns(
          items: conversationHistoryItems(messages,
              stickerMeaning: (_) => '', companion: true),
          messages: messages,
          checkpoint: null,
          capabilities: caps,
          workspaceChatId: workspace,
          injectDepth: (_) {});

  test(
      'only real chat files are advertised and appended rows preserve the prefix',
      () async {
    final previous = PathProviderPlatform.instance;
    final docs = await useTempDocsDir('workspace-media');
    addTearDown(() async {
      PathProviderPlatform.instance = previous;
      await docs.delete(recursive: true);
    });
    final source = File('${(await AppDirs.attachments()).path}/archive.7z')
      ..writeAsBytesSync([1, 2, 3]);
    final rows = <Msg>[];
    var prefix = <String>[];
    for (final kind in [
      MsgKind.file,
      MsgKind.video,
      MsgKind.music,
      MsgKind.photo
    ]) {
      rows.add(Msg(
          id: kind.name,
          out: true,
          time: 1,
          text: 'caption',
          kind: kind,
          data: {
            'name': 'archive.7z',
            'path': source.path,
            'workspacePath': '/chat/stale'
          }));
      final plain = (await history(rows)).last;
      expect(partsToText(plain.content), contains('Tell the user honestly'));
      expect(partsToText(plain.content), isNot(contains('/chat/')));
      final turns = await history(rows, workspace: 'chat');
      final wire = openAiMessages('', turns).map(jsonEncode).toList();
      expect(wire.take(prefix.length), prefix);
      prefix = wire;
      final text = partsToText(turns.last.content);
      expect(text, contains('workspace tools'));
      final guest =
          RegExp(r'/chat/attachments/[^ ]+\.7z').firstMatch(text)!.group(0)!;
      expect(File('${docs.path}/sessions$guest').readAsBytesSync(), [1, 2, 3]);
      expect(turns.last.content.every((part) => part is TextPart), isTrue);
    }
    await source.delete();
    expect(partsToText((await history(rows, workspace: 'chat')).first.content),
        contains('cannot read'));
  });

  test(
      'a PDF falls back to the chat path when a pool retries on a vision-only model',
      () async {
    final previous = PathProviderPlatform.instance;
    final docs = await useTempDocsDir('pdf-route');
    addTearDown(() async {
      PathProviderPlatform.instance = previous;
      await docs.delete(recursive: true);
    });
    final source = File('${(await AppDirs.attachments()).path}/paper.pdf')
      ..writeAsStringSync('%PDF-1.7\n%%EOF');
    final message = Msg(
        id: 'paper',
        out: true,
        time: 1,
        text: '',
        kind: MsgKind.file,
        data: {'path': source.path, 'name': 'paper.pdf'});
    const settings = AiGatewaySettings(providers: [
      Provider(id: 'gateway', baseUrl: 'https://api.openai.com/v1', models: [
        ModelEntry(id: 'reader', pdf: true),
        ModelEntry(id: 'picture', vision: true),
      ]),
    ], pool: [
      PoolEntry(id: 'a', providerId: 'gateway', modelId: 'reader'),
      PoolEntry(id: 'b', providerId: 'gateway', modelId: 'picture'),
    ]);
    final pool = poolCaps(settings, settings.pool);
    final turns = await history([message], caps: pool, workspace: 'chat');
    final pictures = capsOf(settings, 'gateway', 'picture');
    final fallback = attachmentsForTarget(turns, pictures).single.content;
    expect(fallback.whereType<PdfPart>(), isEmpty);
    expect(partsToText(fallback), contains('/chat/attachments/'));
    expect(partsToText(fallback), contains('workspace tools'));
    expect(turns.single.content.last, isA<PdfPart>());
  });

  test(
      'PDF capability follows the route and guards physical size, encryption and recall',
      () async {
    ModelCaps route(ApiProtocol protocol,
            {bool pdf = false, bool vision = false}) =>
        capsOf(
            AiGatewaySettings(providers: [
              Provider(
                  id: 'p',
                  baseUrl: 'https://other.example/v1',
                  protocol: protocol,
                  models: [ModelEntry(id: 'custom', vision: vision, pdf: pdf)])
            ]),
            'p',
            'custom');
    for (final protocol in ApiProtocol.values) {
      expect(route(protocol, pdf: true).pdf, isTrue);
      expect(route(protocol, vision: true).pdf, isFalse);
    }
    final caps = route(ApiProtocol.openaiChat, pdf: true);
    final path = await _file('file.pdf',
        ascii.encode('%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF'));
    addTearDown(() => File(path).delete());
    final message = Msg(
        id: 'pdf',
        out: true,
        time: 1,
        text: 'read me',
        kind: MsgKind.file,
        data: {'path': path, 'name': 'file.pdf', 'size': 1});
    final turn = (await history([message], caps: caps)).single;
    expect(turn.content.last, isA<PdfPart>());
    expect(estimatePartTokens(turn.content.last), greaterThan(0));
    expect(partsToText(turn.content), isNot(contains('unavailable')));
    final imagesOnly = route(ApiProtocol.openaiResponses, vision: true);
    expect(
        partsToText(
            (await history([message], caps: imagesOnly)).single.content),
        contains('cannot read'));
    for (final body in [
      '%PDF-1.4 /Encrypt %%EOF',
      'garbage',
      '%PDF-1.4 ${'x' * (5 * 1024 * 1024)} %%EOF'
    ]) {
      File(path).writeAsStringSync(body);
      expect(
          (await history([message], caps: caps))
              .single
              .content
              .whereType<PdfPart>(),
          isEmpty);
    }
    File(path).writeAsStringSync('%PDF-1.4\n%%EOF');
    message.recalled = true;
    expect(
        (await history([message], caps: caps))
            .single
            .content
            .whereType<PdfPart>(),
        isEmpty);
  });

  test('unreadable image becomes an explicit warning for a vision route',
      () async {
    final path = await _file('spoof.png', utf8.encode('not an image'));
    addTearDown(() => File(path).delete());
    final message = Msg(
      id: 'spoof',
      out: true,
      time: 1,
      text: '',
      kind: MsgKind.photo,
      data: {'name': 'spoof.png', 'path': path, 'size': 12},
    );
    final turns = await buildConversationTurns(
      items: conversationHistoryItems([message], stickerMeaning: (_) => ''),
      messages: [message],
      checkpoint: null,
      capabilities: const ModelCaps(vision: true),
      injectDepth: (_) {},
    );
    final text = partsToText(turns.single.content);
    expect(text, contains('could not be safely decoded'));
    expect(
        turns.expand((turn) => turn.content).whereType<ImagePart>(), isEmpty);
  });
}

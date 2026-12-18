import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:paradise/data/ai/prompt.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/persona/tavern_card.dart';
import 'package:paradise/data/world_book/world_book.dart';

void main() {
  test('imports card data with a lore book and legacy fields', () {
    final card = TavernCardCodec.decodeJson(jsonEncode({
      'spec': 'chara_card_v3',
      'data': {
        'name': 'Rin',
        'description': 'A pilot',
        'personality': 'Brave',
        'first_mes': 'Hello',
        'mes_example': '<START>\n{{user}}: Go\n<START>\n{{char}}: Ready',
        'creator_notes': 'Creator',
        'character_book': {
          'entries': [
            {
              'keys': ['ship'],
              'secondary_keys': ['crew'],
              'enabled': true,
              'content': 'Blue lantern',
              'insertion_order': 8,
              'position': 'at_depth',
              'extensions': {'depth': 3, 'group': 'lights'}
            }
          ]
        },
      },
    }));
    expect(card.name, 'Rin');
    expect(card.prompt, contains('Personality\nBrave'));
    expect(card.examples, '{{user}}: Go\n{{char}}: Ready');
    expect(card.worldEntries.single.keys, ['ship']);
    expect(card.worldEntries.single.secondaryKeys, ['crew']);
    expect(card.worldEntries.single.inclusionGroup, 'lights');
    expect(
        TavernCardCodec.decodeJson('{"name":"Legacy","description":"Old"}')
            .name,
        'Legacy');
  });

  test('exports metadata to PNG and imports the V3 card', () {
    final avatar = image.encodePng(image.Image(width: 2, height: 2));
    final persona = Persona(
        name: 'Mira',
        prompt: '{{char}}',
        color: 1,
        greeting: 'Hi',
        examples: '{{user}}: Hey',
        bio: 'Note');
    final book = WorldBook(id: 'book', name: 'Ship', entries: [
      WorldEntry(
          id: 'entry', keys: ['deck'], content: 'Lantern', constant: true),
    ]);
    final png = TavernCardCodec.encodePng(
        avatar, TavernCardCodec.encodeJson(persona, [book]));
    final card = TavernCardCodec.decodeBytes(png);
    expect(card.name, 'Mira');
    expect(card.greeting, 'Hi');
    expect(card.worldEntries.single.content, 'Lantern');
    expect(card.image, png);
  });

  test('reads CHARX card JSON and rejects traversal paths', () {
    final json = utf8.encode(
        '{"data":{"name":"Zip","assets":[{"type":"icon","uri":"assets/avatar.png"}]}}');
    final archive = Archive()
      ..addFile(ArchiveFile('card.json', json.length, json))
      ..addFile(ArchiveFile('assets/other.png', 1, [1]))
      ..addFile(ArchiveFile('assets/avatar.png', 1, [2]));
    final bytes = ZipEncoder().encode(archive);
    final card = TavernCardCodec.decodeBytes(bytes);
    expect(card.name, 'Zip');
    expect(card.image, [2]);

    final unsafe = Archive()
      ..addFile(ArchiveFile('../card.json', 2, [123, 125]))
      ..addFile(ArchiveFile('icon.png', 1, [0]));
    final unsafeBytes = ZipEncoder().encode(unsafe);
    expect(
        () => TavernCardCodec.decodeBytes(unsafeBytes), throwsFormatException);
  });

  test('rejects PNG chunks with an invalid CRC', () {
    final png = TavernCardCodec.encodePng(
      image.encodePng(image.Image(width: 1, height: 1)),
      TavernCardCodec.encodeJson(
          Persona(name: 'Rin', prompt: '', color: 0), const []),
    );
    final damaged = [...png]..[png.length - 1] ^= 1;
    expect(() => TavernCardCodec.decodeBytes(damaged), throwsFormatException);
  });

  test('expands common macros using the supplied clock', () {
    final result = expandMacros(
      '{{// note}}{{char}}/{{user}} {{date}} {{time}} {{weekday}} {{pick::red::blue}}',
      'Rin',
      'Kai',
      now: DateTime(2026, 12, 18, 9, 7),
      random: Random(0),
    );
    expect(result, 'Rin/Kai 2026-12-18 09:07 Friday blue');
  });
}

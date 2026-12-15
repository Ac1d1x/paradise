import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup/backup_module.dart';

void main() {
  Map<String, dynamic> chat(String id, {int msgs = 1}) => {
        'id': id,
        'persona': {'name': 'p', 'prompt': 'x', 'color': 0},
        'msgs': [
          for (var i = 0; i < msgs; i++)
            {'id': 'm$i', 'out': false, 'text': 't$i', 'time': i},
        ],
        'unread': 0,
      };

  BackupDoc docOf(List<Map<String, dynamic>> chats) => BackupDoc(
        version: backupArchiveVersion,
        appVersion: '1.10.0',
        exportedAt: DateTime.utc(2026, 10, 6, 12, 30),
        chats: chats,
        personas: const [],
        stickers: null,
        memory: null,
        human: null,
        tasks: null,
        settings: const {},
        ai: null,
      );

  group('BackupDoc & BackupReport', () {
    test('message counts across chats add up', () {
      final doc = docOf([chat('a', msgs: 3), chat('b', msgs: 7)]);
      expect(doc.chats.length, 2);
      expect(doc.messageCount, 10);
    });

    test('BackupReport.hasChanges tracks all restored domains', () {
      final r = BackupReport();
      expect(r.hasChanges, isFalse);
      r.worldBooks = 1;
      expect(r.hasChanges, isTrue);
      final s = BackupReport()..skills = 2;
      expect(s.hasChanges, isTrue);
      final k = BackupReport()..secrets = 1;
      expect(k.hasChanges, isTrue);
    });
  });

  group('choosing chats', () {
    test('a fresh restore takes everything', () {
      final doc = docOf([chat('a'), chat('b')]);
      final r = selectChats(doc, const [], overwrite: false);
      expect(r.take.map((c) => c['id']), ['a', 'b']);
      expect(r.skipped, isEmpty);
    });

    test('without overwrite an existing chat is left alone', () {
      final doc = docOf([chat('a'), chat('b')]);
      final r = selectChats(doc, const ['a'], overwrite: false);
      expect(r.take.map((c) => c['id']), ['b']);
      expect(r.skipped.single, contains('already here'));
    });

    test('with overwrite it replaces', () {
      final doc = docOf([chat('a')]);
      final r = selectChats(doc, const ['a'], overwrite: true);
      expect(r.take.map((c) => c['id']), ['a']);
      expect(r.skipped, isEmpty);
    });

    test('a chat with no id is reported rather than silently dropped', () {
      final doc = docOf([
        chat('a'),
        {'persona': {}},
      ]);
      final r = selectChats(doc, const [], overwrite: false);
      expect(r.take.length, 1);
      expect(r.skipped.single, contains('no id'));
    });
  });
}

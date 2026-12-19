import 'dart:io';

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paradise/data/models.dart';
import 'package:paradise/data/conversation/skill_tool.dart';
import 'package:paradise/data/skills/skill.dart';
import 'package:paradise/data/skills/skill_prompt.dart';
import 'package:paradise/data/skills/skill_store.dart';
import 'package:paradise/data/store.dart';

const _md = '''---
name: Pdf Tools
description: Extract text and tables from PDF files.
---

# Pdf Tools

Do the thing.
''';

Future<SkillStore> _store(Directory dir) async {
  SharedPreferences.setMockInitialValues({});
  final sp = await SharedPreferences.getInstance();
  return SkillStore.load(sp, dir: dir);
}

void main() {
  group('skill document', () {
    test('parses frontmatter and validates', () {
      final doc = SkillDoc.parse(_md);
      expect(doc.name, 'Pdf Tools');
      expect(doc.description, 'Extract text and tables from PDF files.');
      expect(doc.validate(), isEmpty);
    });

    test('missing fields are reported', () {
      expect(SkillDoc.parse('just words').validate(), isNotEmpty);
      expect(SkillDoc.parse('---\nname: x\n---\nbody').validate(),
          contains('missing description'));
    });

    test('falls back to the first heading for the name', () {
      final doc = SkillDoc.parse('# Helper\n\nDoes things.');
      expect(doc.name, 'Helper');
    });

    test('slugify is stable and bounded', () {
      expect(skillSlug('Pdf Tools'), 'pdf-tools');
      expect(skillSlug('  ...  '), 'skill');
      expect(skillSlug('A' * 100).length, lessThanOrEqualTo(64));
    });

    test('descriptions clip without splitting emoji', () {
      final clipped = clipDescription('${'a' * 190}${'😀' * 20}bbbb', 200);
      expect(clipped.characters.length, lessThanOrEqualTo(200));
      expect(clipped, isNot(contains('bbbb')));
    });
  });

  group('listing fragment', () {
    Skill skill(String id,
        {int useCount = 0, String description = 'does things'}) {
      final now = DateTime.utc(2026, 1, 1);
      return Skill(
          id: id,
          name: id,
          description: description,
          dir: '/tmp/$id',
          mdPath: '/tmp/$id/SKILL.md',
          enabled: true,
          useCount: useCount,
          source: SkillSource.paste,
          installedAt: now,
          updatedAt: now);
    }

    test('overflow skills are discoverable without counting a catalogue lookup',
        () async {
      final skills = [
        for (var i = 0; i < 45; i++)
          skill('item-${i.toString().padLeft(2, '0')}', useCount: i)
      ];
      final fragment = buildAvailableSkillsFragment(skills);
      expect(fragment, contains('page'));
      final tool = readSkillTool(
          available: () => skills,
          readSkill: (_) async => fail('listing should not read a body'))!;
      final second = await tool.run({'page': 2});
      expect(second, contains('item-20'));
      expect(second, isNot(contains('item-40')));
      expect(await tool.run({'page': 3}), contains('item-44'));
      final popular = await tool.run({'page': 1, 'sort': 'usage'});
      expect(popular, contains('item-44'));
      expect(popular, isNot(contains('item-00')));
    });

    test('names the reader tool and every id', () {
      final fragment = buildAvailableSkillsFragment([skill('pdf-tools')]);
      expect(fragment, contains('<available_skills>'));
      expect(fragment, contains('read_skill'));
      expect(fragment, contains('pdf-tools'));
      expect(fragment.trimRight(), endsWith('</available_skills>'));
    });

    test('caps at twenty, but always prints the ids in lexicographic order',
        () {
      final skills = [
        for (var i = 0; i < 21; i++)
          skill('s${i.toString().padLeft(2, '0')}', useCount: i == 7 ? 5 : 0)
      ];
      final fragment = buildAvailableSkillsFragment(skills);
      expect(RegExp(r'^- ', multiLine: true).allMatches(fragment).length, 20);
      final ids = fragment
          .split('\n')
          .where((line) => line.startsWith('- '))
          .map((line) => line.substring(2).split(' — ').first)
          .toList();
      expect(ids, List.generate(20, (i) => 's${i.toString().padLeft(2, '0')}'));
      expect(ids, contains('s07'));
      expect(ids, isNot(contains('s20')));

      // read_skill bumps one use count; membership and bytes must not move
      skills[7] = skill('s07', useCount: 9);
      expect(buildAvailableSkillsFragment(skills), fragment);
    });
  });

  group('skill store', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('skills-test');
    });

    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('invalid and failed staged replacements leave the old version live',
        () async {
      final store = await _store(dir);
      final skill = await store.importFromText(_md);
      final entries = await store.exportForBackup();
      await expectLater(
          store.importFromBackup([
            ...entries,
            const SkillBackupEntry(meta: {'id': 'bad'}, files: {})
          ], overwrite: true),
          throwsFormatException);
      await expectLater(
          store.importFromBackup(entries,
              overwrite: true, commit: () async => throw StateError('db')),
          throwsStateError);
      expect(await File(skill.mdPath).readAsString(), _md);
      final prefs = await SharedPreferences.getInstance();
      final reload = await SkillStore.load(prefs, dir: dir);
      expect(reload.skills.single.mdPath, skill.mdPath);
      await reload.importFromBackup(entries, overwrite: true);
      expect(
          (await SkillStore.load(prefs, dir: dir)).skills.single.id, skill.id);
      await reload.importFromBackup([], overwrite: true);
      expect((await SkillStore.load(prefs, dir: dir)).skills, isEmpty);
    });

    test('a failed deletion cannot resurrect a disabled skill after restart',
        () async {
      final store = await _store(dir);
      final skill = await store.importFromText(_md);
      await store.setEnabled(skill.id, false);
      store.deleteDirectory =
          (_) async => throw const FileSystemException('busy');
      await store.delete(skill.id);
      expect(await File(skill.mdPath).exists(), isTrue);
      final reload = await SkillStore.load(
          await SharedPreferences.getInstance(),
          dir: dir);
      expect(reload.skills, isEmpty);
      expect(await File(skill.mdPath).exists(), isFalse);
    });

    test('missing installed files fail export', () async {
      final store = await _store(dir);
      final skill = await store.importFromText(_md);
      await File(skill.mdPath).delete();
      await expectLater(store.exportForBackup(), throwsFormatException);
    });

    test('parallel imports allocate distinct IDs and persist all counts',
        () async {
      final store = await _store(dir);
      final imported = await Future.wait(
          [store.importFromText(_md), store.importFromText(_md)]);
      expect(imported.map((s) => s.id).toSet(), hasLength(2));
      await Future.wait([
        store.rescan(),
        for (var i = 0; i < 8; i++) store.incrementUse(imported.first.id)
      ]);
      final reload = await SkillStore.load(
          await SharedPreferences.getInstance(),
          dir: dir);
      expect(reload.byId(imported.first.id)!.useCount, 8);
      final zip = await store.exportZip(imported.first.id, dir);
      expect((await store.importFromFile(zip.path)).name, imported.first.name);
    });

    test('paste import, enable switch, read and delete', () async {
      final store = await _store(dir);
      final skill = await store.importFromText(_md);
      expect(skill.id, 'pdf-tools');
      expect(store.skills.length, 1);

      await store.setEnabled(skill.id, false);
      expect(store.resolveFor(null), isEmpty);
      await store.setEnabled(skill.id, true);
      expect(store.resolveFor(null).length, 1);

      final body = await store.readSkill(skill.id);
      expect(body, contains('Do the thing.'));
      expect(store.byId(skill.id)!.useCount, 1);

      await store.delete(skill.id);
      expect(store.skills, isEmpty);
    });

    test('a role filter names exactly its skills', () async {
      final store = await _store(dir);
      await store.importFromText(_md);
      await store.importFromText(
          '---\nname: Helper\ndescription: Helps out.\n---\nbody');
      expect(store.resolveFor(null).length, 2);
      expect(store.resolveFor(['pdf-tools']).map((s) => s.id), ['pdf-tools']);
      expect(store.resolveFor([]), isEmpty);
      // unknown ids are dropped, never crash the prompt
      expect(store.resolveFor(['pdf-tools', 'gone']).map((s) => s.id),
          ['pdf-tools']);
    });

    test('a duplicate name gets a numbered id', () async {
      final store = await _store(dir);
      final a = await store.importFromText(_md);
      final b = await store.importFromText(_md);
      expect(a.id, 'pdf-tools');
      expect(b.id, 'pdf-tools-2');
    });

    test('an invalid document is refused', () async {
      final store = await _store(dir);
      expect(() => store.importFromText('nothing here'), throwsFormatException);
    });
  });

  group('role binding', () {
    test('skill ids round trip through json, missing means follow global',
        () async {
      final p = Persona(name: 'A', prompt: 'p', color: 1);
      expect(p.skillIds, isNull);
      final plain = Persona.fromJson({'name': 'A', 'prompt': 'x', 'color': 1});
      expect(plain.skillIds, isNull);

      p.skillIds = ['a', 'b'];
      final back = Persona.fromJson(p.toJson());
      expect(back.skillIds, ['a', 'b']);
    });

    test('the listing follows the role filter and the tool gate', () async {
      SharedPreferences.setMockInitialValues({});
      final st = await Store.load();
      final chat = st.createChat('A', 'be helpful');
      // no skills installed: nothing injected, no tool
      expect(st.skillFragmentFor(chat), isEmpty);
      expect(st.skillToolFor(chat), isNull);

      final skill = await st.skills.importFromText(_md);
      // skills are a peer capability module now, independent of the
      // humanized layer or agent mode
      expect(st.skillFragmentFor(chat), contains(skill.id));
      expect(st.skillToolFor(chat), isNotNull);

      // the skills module's own switch is the only thing that withholds it
      st.setSkillsEnabled(false);
      expect(st.skillFragmentFor(chat), isEmpty);

      // turning the peer module back on restores the listing and reader tool
      st.setSkillsEnabled(true);
      expect(st.skillFragmentFor(chat), contains(skill.id));
      expect(st.skillToolFor(chat), isNotNull);

      final reader = st.skillToolFor(chat)!;
      final other = await st.skills.importFromText(_md);
      st.setPersonaSkills(chat, [other.id]);
      expect(await reader.run({'skill': skill.id}), startsWith('Error:'));
      expect(st.skills.byId(skill.id)!.useCount, 0);
      await st.skills.delete(other.id);
      // the role opts out entirely
      st.setPersonaSkills(chat, []);
      expect(st.skillFragmentFor(chat), isEmpty);

      // back to following the global set
      st.setPersonaSkills(chat, null);
      expect(st.skillFragmentFor(chat), contains(skill.id));
    });
  });
}

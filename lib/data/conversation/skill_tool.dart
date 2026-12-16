import '../skills/skill.dart';
import '../skills/skill_prompt.dart';
import 'reply_tool.dart';

/// Reads an installed skill's full instructions on demand.
HTool? readSkillTool({
  required List<Skill> Function() available,
  required Future<String?> Function(String id) readSkill,
}) {
  if (available().isEmpty) return null;
  return HTool(
    'read_skill',
    'Read an installed skill by its id and follow the returned instructions. '
        'Pass a page without a skill to browse the permitted catalogue.',
    {
      'page': {
        'type': 'integer',
        'minimum': 1,
        'description': 'List up to 20 skills, starting at page 1.'
      },
      'sort': {
        'type': 'string',
        'enum': ['id', 'usage']
      },
      'skill': {
        'type': 'string',
        'description':
            'Skill id as listed in <available_skills>, for example "pdf-tools".',
      },
    },
    (args) async {
      final skills = available();
      final raw = args['skill'] ?? args['id'] ?? args['name'] ?? '';
      final id = '$raw'.trim();
      if (id.isEmpty) {
        final page = args['page'];
        if (page is! int || page < 1) {
          return 'Error: supply a skill id or a positive page number.';
        }
        final selected =
            skillPage(skills, page, byUsage: args['sort'] == 'usage');
        if (selected.isEmpty) return 'No skills on this page.';
        final pages =
            (skills.length + availableSkillsCap - 1) ~/ availableSkillsCap;
        return [
          'Page $page of $pages',
          for (final skill in selected)
            '${skill.id} — ${clipDescription(skill.description, availableSkillsDescriptionChars)}'
        ].join('\n');
      }
      final body = skills.any((s) => s.enabled && s.id == id)
          ? await readSkill(id)
          : null;
      if (body == null) {
        return 'Error: no enabled skill named "$id". List page 1 to browse.';
      }
      return body;
    },
  );
}

import '../skills/skill.dart';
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
        'Call it before doing a task that matches a skill description.',
    {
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
        final ids = skills.map((s) => s.id).join(', ');
        return 'Error: skill is required. Available: $ids.';
      }
      final body = skills.any((s) => s.enabled && s.id == id)
          ? await readSkill(id)
          : null;
      if (body == null) {
        final ids = skills.map((s) => s.id).join(', ');
        return 'Error: no enabled skill named "$id". Available: $ids.';
      }
      return body;
    },
    required: const ['skill'],
  );
}

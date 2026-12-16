import 'skill.dart';

/// How many skills fit into one listing. The model reads the full text on
/// demand, so the list only needs the entries it can plausibly choose from.
const availableSkillsCap = 20;

/// Descriptions longer than this are clipped in the listing; the full text
/// still ships inside the skill itself.
const availableSkillsDescriptionChars = 200;

/// The listing block appended to the system prompt. Each entry names the id
/// the `read_skill` tool takes, so the model can fetch the instructions for
/// exactly the skill whose description matches the task.
String buildAvailableSkillsFragment(List<Skill> skills) {
  final selected = skillPage(skills, 1);
  final buf = StringBuffer()
    ..writeln('<available_skills>')
    ..writeln(
      'Use a skill when the task matches its description: call read_skill '
      'with its id first and follow the returned instructions. '
      'Only read the skills you actually need.',
    );
  if (skills.length > availableSkillsCap) {
    buf.writeln(
        'More skills available. Call read_skill with page 2 for the next '
        'page or page 1 and sort "usage" for frequently used skills.');
  }
  for (final skill in selected) {
    final description =
        clipDescription(skill.description, availableSkillsDescriptionChars);
    buf.writeln('- ${skill.id} — $description');
  }
  buf.write('</available_skills>');
  return buf.toString();
}

/// Keep usage ranking in on-demand results so reads preserve the system prefix.
List<Skill> skillPage(List<Skill> skills, int page, {bool byUsage = false}) {
  if (page < 1 ||
      page > (skills.length + availableSkillsCap - 1) ~/ availableSkillsCap) {
    return const [];
  }
  final ordered = [...skills]..sort((a, b) {
      if (byUsage && a.useCount != b.useCount) {
        return b.useCount.compareTo(a.useCount);
      }
      return a.id.compareTo(b.id);
    });
  return ordered
      .skip((page - 1) * availableSkillsCap)
      .take(availableSkillsCap)
      .toList();
}

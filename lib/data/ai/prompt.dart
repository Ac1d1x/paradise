import 'dart:math';

import '../models.dart';
import '../../l10n/x.dart';
import 'wire.dart';
import 'content.dart';

// locked so the assistant always knows the transport and the language
final _baseInstruction = [
  'You are chatting with someone via IM. Match their language. Stay in character and never identify as AI.',
  r'Fence code with ```lang. Use LaTeX $..$ inline or $$..$$ on its own line. Never use TikZ.',
].join('\n');

const _notesHeader =
    'Author notes (for your understanding only, never mention them in conversation):';

/// The persona card body, worded so the model reads it as a fact sheet about
/// the person on the other side rather than as one more instruction block.
const _userHeader = 'About the person you are talking to:';

class PromptInput {
  const PromptInput({
    required this.personaName,
    required this.personaPrompt,
    required this.personaBio,
    required this.userName,
    required this.userBio,
    required this.userDescription,
    required this.userPosition,
    this.personaExamples = '',
  });

  final String personaName;
  final String personaPrompt;
  final String personaBio;
  final String userName;
  final String userBio;

  /// The persona card body, macros already expanded by the caller
  final String userDescription;
  final PersonaPosition userPosition;

  /// `{{user}}:` / `{{char}}:` transcript lines, the SillyTavern example
  /// messages slot. They lock in the voice, they are never quoted back.
  final String personaExamples;
}

// the user name and bio go in so the character knows who it is talking to
String buildSystemPrompt(PromptInput input) {
  final userName =
      input.userName.trim().isEmpty ? 'the user' : input.userName.trim();
  final blocks = <String>[_baseInstruction];

  blocks.add('Your name is "${input.personaName}".');
  blocks.add('They are called "$userName".');

  if (input.userBio.trim().isNotEmpty) {
    blocks.add('About them:\n${input.userBio.trim()}');
  }
  if (input.personaPrompt.trim().isNotEmpty) {
    blocks.add('Your persona:\n${input.personaPrompt.trim()}');
  }
  if (input.personaBio.trim().isNotEmpty) {
    blocks.add('$_notesHeader\n${input.personaBio.trim()}');
  }
  if (input.personaExamples.trim().isNotEmpty) {
    blocks.add(
        'Example dialogue (for rhythm and voice only, never to be quoted back):\n${formatExamples(input.personaExamples)}');
  }

  // atDepth goes in as a real turn in the history instead, see the store
  if (input.userPosition != PersonaPosition.none &&
      input.userPosition != PersonaPosition.atDepth) {
    final card = input.userDescription.trim();
    if (card.isNotEmpty) {
      switch (input.userPosition) {
        // ahead of everything else, so it survives a chat whose tail was cut
        case PersonaPosition.topNote:
          blocks.insert(1, '$_userHeader\n$card');
        // the classic slot, folded into the short blurb it extends
        case PersonaPosition.inPrompt:
          final at = blocks.indexWhere((b) => b.startsWith('About them:'));
          if (at < 0) {
            blocks.add('$_userHeader\n$card');
          } else {
            blocks[at] = 'About them:\n${input.userBio.trim()}\n\n$card';
          }
        // the last thing read before the conversation itself starts
        case PersonaPosition.bottomNote:
          blocks.add('$_userHeader\n$card');
        case PersonaPosition.atDepth:
        case PersonaPosition.none:
          break;
      }
    }
  }

  return blocks.join('\n\n');
}

// silentywaiver style macro expansion
String expandMacros(String text, String charName, String userName,
    {DateTime? now, Random? random}) {
  if (!text.contains('{{')) return text;
  final clock = now ?? DateTime.now();
  final chooser = random ?? Random();
  var result = text.replaceAll(_macroComment, '');
  result = result.replaceAllMapped(
      _macroChoice, (match) {
    final choices = match.group(2)!.split('::');
    return choices.isEmpty ? '' : choices[chooser.nextInt(choices.length)];
  });
  result = result.replaceAllMapped(
      _macroTime,
      (_) =>
          '${clock.hour.toString().padLeft(2, '0')}:${clock.minute.toString().padLeft(2, '0')}');
  result = result.replaceAllMapped(
      _macroDate,
      (_) =>
          '${clock.year.toString().padLeft(4, '0')}-${clock.month.toString().padLeft(2, '0')}-${clock.day.toString().padLeft(2, '0')}');
  result = result.replaceAllMapped(
      _macroWeekday,
      (_) => _weekday(clock.weekday));
  return result
      .replaceAll(
          _macroChar,
          charName)
      .replaceAll(
          _macroUser, userName);
}

final _macroComment = RegExp(r'\{\{//.*?\}\}', dotAll: true);
final _macroChoice = RegExp(r'\{\{(random|pick)::(.*?)\}\}',
          caseSensitive: false, dotAll: true);
final _macroTime = RegExp(r'\{\{time\}\}', caseSensitive: false);
final _macroDate = RegExp(r'\{\{date\}\}', caseSensitive: false);
final _macroWeekday = RegExp(r'\{\{weekday\}\}', caseSensitive: false);
final _macroChar = RegExp(r'\{\{char\}\}|\{\{persona\}\}|\{\{ai\}\}',
              caseSensitive: false);
final _macroUser = RegExp(r'\{\{user\}\}|\{\{me\}\}', caseSensitive: false);

String _weekday(int weekday) {
  const english = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday'
  ];
  const chinese = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  const traditional = ['週一', '週二', '週三', '週四', '週五', '週六', '週日'];
  final locale = L10n.current.localeName;
  final names = locale == 'zh_Hant'
      ? traditional
      : locale.startsWith('zh')
          ? chinese
          : english;
  return names[weekday - 1];
}

/// SillyTavern's in-chat depth injection. The persona block lands `depth`
/// messages back from the newest one and carries no sourceId, so whatever
/// rebuilds attachments downstream passes it through untouched.
///
/// The slot is then nudged forward off a user turn. Landing straight after a
/// reply makes the card read as part of the assistant's own last message,
/// while landing before a question reads as context the model is about to
/// answer. Returns the same list, edited in place.
List<ChatTurn> injectPersonaDepth(List<ChatTurn> turns, String text,
    {required int depth, required PersonaRole role}) {
  final body = text.trim();
  if (body.isEmpty || turns.isEmpty) return turns;
  final back = depth < 1 ? 1 : depth;
  var at = turns.length - back;
  if (at < 0) at = 0;
  // step over any user turn so the card never trails an answer it is not part of
  while (at < turns.length && turns[at].role == 'user') {
    at++;
  }
  final name = switch (role) {
    PersonaRole.user => 'user',
    PersonaRole.assistant => 'assistant',
    PersonaRole.system => 'system',
  };
  turns.insert(at.clamp(0, turns.length), ChatTurn(name, [TextPart(body)]));
  return turns;
}

// the example block reads as a transcript so the model can imitate the rhythm
String formatExamples(String raw) => raw
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) {
      final m = RegExp(r'^(.+?)\s*[:：]\s*(.*)$').firstMatch(line);
      if (m == null) return line;
      final who = m.group(1)!.trim();
      final body = m.group(2)!;
      if (RegExp(r'^(me|user|用户)$', caseSensitive: false).hasMatch(who))
        return '{{user}}: $body';
      if (RegExp(r'^(you|assistant|ai|char|助手)$', caseSensitive: false)
          .hasMatch(who)) return '{{char}}: $body';
      return line;
    }).join('\n');

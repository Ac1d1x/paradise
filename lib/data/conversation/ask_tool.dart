import 'reply_tool.dart';

typedef AgentAskPoll = Future<String> Function(
  String question,
  List<String> options, {
  required bool multi,
});

HTool askQuestionTool(AgentAskPoll askPoll) => HTool(
      'ask',
      'Ask the user a question with tappable options when you need a decision or clarification before continuing. Sends a poll card and waits for the answer. Use single for one choice, multi when several may apply.',
      {
        'question': {
          'type': 'string',
          'description': 'The question shown on the card.',
        },
        'options': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': '2-10 short options the user can tap.',
        },
        'type': {
          'type': 'string',
          'description': 'single (default) or multi.',
          'enum': ['single', 'multi'],
        },
      },
      (args) async {
        final question = (args['question'] ?? '').toString().trim();
        final options = [
          for (final option in (args['options'] as List? ?? const []))
            '$option'.trim()
        ].where((option) => option.isNotEmpty).take(10).toList();
        if (question.isEmpty) return 'Error: question is required.';
        if (options.length < 2) return 'Error: give at least 2 options.';
        final multi =
            (args['type'] ?? '').toString().trim().toLowerCase() == 'multi';
        return askPoll(question, options, multi: multi);
      },
      required: ['question', 'options'],
    );

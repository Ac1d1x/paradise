import '../../conversation/reply_tool.dart';
import '../memory.dart';
import 'companion_tool_context.dart';

/// Feelings, long-term memory, editable world notes and tuning scores.
List<HTool> companionMemoryTools(CompanionToolContext ctx) {
  final c = ctx.chat;
  final hh = ctx.hub;
  final hs = ctx.settings;
  final st = ctx.state;

  return [
    HTool(
      'adjust_feeling',
      'Change your own mood, affection or energy by a delta (-30..30), e.g. after praise, an insult or a long day.',
      {
        'mood': p('number', 'delta'),
        'affection': p('number', 'delta'),
        'energy': p('number', 'delta'),
        'reason': p('string', 'why'),
      },
      (a) async {
        st.adjust(
          mood: numArg(a, 'mood', 0).clamp(-30, 30),
          affection: numArg(a, 'affection', 0).clamp(-30, 30),
          energy: numArg(a, 'energy', 0).clamp(-30, 30),
          reason: strArg(a, 'reason'),
        );
        st.evaluateStage(ctx.nowMs);
        return 'Now mood ${st.mood.round()}, affection ${st.affection.round()}, energy ${st.energy.round()}, stage ${st.stage.name}.';
      },
    ),
    HTool(
      'write_memory',
      'Store something about the user or your shared life.',
      {
        'type': p('string', 'Kind of memory', values: ['preference', 'event', 'promise', 'todo', 'conflict']),
        'content': p('string', 'The memory in one sentence.'),
        'weight': p('number', 'Importance 0.1-5, default 1.'),
        'due_in_minutes': p('integer', 'For todos and promises with a time.'),
      },
      (a) async {
        final due = intArg(a, 'due_in_minutes', 0);
        final m = hh.memory.write(
          memTypeOf(strArg(a, 'type', 'event')),
          strArg(a, 'content'),
          weight: numArg(a, 'weight', 1),
          dueAt: due > 0 ? ctx.nowMs + due * 60000 : 0,
        );
        hh.changed();
        return 'Saved ${m.id}.';
      },
      required: ['content'],
    ),
    HTool(
      'read_memory',
      'Search your long term memory.',
      {
        'query': p('string', 'words to look for'),
        'type': p('string', 'optional type filter'),
        'limit': p('integer', 'max entries'),
      },
      (a) async {
        final list = hh.memory.read(
          query: strArg(a, 'query'),
          type: a['type'] == null ? null : memTypeOf(a['type'].toString()),
          limit: intArg(a, 'limit', 8),
        );
        hh.changed();
        if (list.isEmpty) return 'No memory found.';
        return list
            .map((m) => '${m.id} [${m.type.name}] w=${m.weight.toStringAsFixed(1)} ${m.content}')
            .join('\n');
      },
    ),
    HTool(
      'complete_todo',
      'Mark a todo or promise as finished.',
      {'id': p('string', 'memory id')},
      (a) async {
        final ok = hh.memory.complete(strArg(a, 'id'));
        hh.changed();
        return ok ? 'Done.' : 'No memory with that id.';
      },
      required: ['id'],
    ),
    HTool(
      'update_world_entry',
      'Refine one entry of your own world book, the ones the user marked as yours to adjust. Make a small change in the spirit of the original; never rewrite it into a different fact, and never touch an entry you were not given.',
      {
        'entry_id': p('string', 'id of the entry, from your own world book notes'),
        'content': p('string', 'the new body of that entry, complete'),
      },
      (a) async {
        final id = strArg(a, 'entry_id').trim();
        final value = strArg(a, 'content').trim();
        if (id.isEmpty) return 'Error: entry_id is required.';
        if (value.isEmpty) return 'Error: the new body must not be empty.';
        for (final bookId in c.persona.worldBookIds ?? const <String>[]) {
          final book = ctx.worldBooks.byId(bookId);
          if (book == null) continue;
          final entry = book.entryById(id);
          if (entry == null) continue;
          if (!entry.aiEditable) return 'Error: that entry is yours to read, not to edit.';
          entry.content = value;
          await ctx.worldBooks.upsertEntry(book.id, entry);
          return 'Entry updated.';
        }
        return 'Error: no entry with that id is editable by you.';
      },
      required: ['entry_id', 'content'],
    ),
    HTool(
      'adjust_rating',
      'Infer how the user feels about you from their behaviour and adjust the tuning scores (1-5).',
      {
        'metric': p('string', 'which score', values: ['human_likeness', 'annoyance', 'satisfaction']),
        'delta': p('number', '-1..1'),
        'reason': p('string', 'evidence'),
      },
      (a) async {
        if (!hs.autoRate) return 'Automatic rating is turned off by the user.';
        final delta = numArg(a, 'delta', 0).clamp(-1, 1).toDouble();
        switch (strArg(a, 'metric')) {
          case 'human_likeness':
            hs.humanScore = (hs.humanScore + delta).clamp(1, 5);
          case 'annoyance':
            hs.annoyScore = (hs.annoyScore + delta).clamp(1, 5);
          case 'satisfaction':
            hs.satisfaction = (hs.satisfaction + delta).clamp(1, 5);
        }
        hh.changed();
        return 'Noted.';
      },
      required: ['metric', 'delta'],
    ),
  ];
}

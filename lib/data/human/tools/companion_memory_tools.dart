import '../../conversation/reply_tool.dart';
import '../memory.dart';
import 'companion_tool_context.dart';

/// One `memory` tool covering search, save, completion and, when the role's
/// world book exposes an AI-editable entry, a narrowly scoped world update.
///
/// The old read/write/complete/adjust-rating family was four separate tools
/// that all answered the same question. The action enum carries the same
/// capability without filling the tool list.
List<HTool> companionMemoryTools(CompanionToolContext ctx) {
  final hh = ctx.hub;
  final actions = [
    'search',
    'save',
    'complete',
    if (_hasEditableWorld(ctx)) 'update_world',
  ];

  return [
    HTool(
      'memory',
      'Your long-term memory. action search looks up what you already know, '
          'save stores a preference, event, promise, todo or conflict, and '
          'complete closes a todo or promise by id.'
          '${actions.contains('update_world') ? ' update_world refines one of your own editable world-book entries.' : ''}',
      {
        'action': p('string', 'What to do.', values: actions),
        'query': p('string', 'Words to look for, for search.'),
        'limit': p('integer', 'Maximum entries for search, default 8.'),
        'type': p('string', 'Kind of memory, for save.',
            values: ['preference', 'event', 'promise', 'todo', 'conflict']),
        'content': p('string', 'The memory in one sentence, for save.'),
        'weight': p('number', 'Importance 0.1-5, default 1, for save.'),
        'due_in_minutes': p('integer',
            'For a todo or promise with a time, for save.'),
        'id': p('string', 'Memory id, for complete.'),
        'entry_id': p('string', 'World-book entry id, for update_world.'),
        'world_content': p('string',
            'The complete new body of that entry, for update_world.'),
      },
      (a) async {
        switch (strArg(a, 'action', 'search')) {
          case 'search':
            final list = hh.memory.read(
              query: strArg(a, 'query'),
              type: a['type'] == null ? null : memTypeOf('${a['type']}'),
              limit: intArg(a, 'limit', 8),
              chatId: ctx.chat.id,
            );
            hh.changed();
            if (list.isEmpty) return 'No memory found.';
            return list
                .map((m) =>
                    '${m.id} [${m.type.name}] w=${m.weight.toStringAsFixed(1)} ${m.content}')
                .join('\n');
          case 'save':
            final content = strArg(a, 'content').trim();
            if (content.isEmpty) return 'Error: content is required.';
            final due = intArg(a, 'due_in_minutes', 0);
            final m = hh.memory.write(
              memTypeOf(strArg(a, 'type', 'event')),
              content,
              weight: numArg(a, 'weight', 1),
              dueAt: due > 0 ? ctx.nowMs + due * 60000 : 0,
              chatId: ctx.chat.id,
            );
            hh.changed();
            return 'Saved ${m.id}.';
          case 'complete':
            final id = strArg(a, 'id').trim();
            if (id.isEmpty) return 'Error: id is required.';
            final ok = hh.memory.complete(id);
            hh.changed();
            return ok ? 'Done.' : 'No memory with that id.';
          case 'update_world':
            return _updateWorld(ctx, a);
          default:
            return 'Error: action must be one of ${actions.join(', ')}.';
        }
      },
      required: ['action'],
    ),
  ];
}

bool _hasEditableWorld(CompanionToolContext ctx) {
  try {
    for (final id in ctx.chat.persona.worldBookIds ?? const <String>[]) {
      final book = ctx.worldBooks.byId(id);
      if (book == null) continue;
      if (book.entries.any((entry) => entry.aiEditable && entry.enabled)) {
        return true;
      }
    }
  } catch (_) {}
  return false;
}

Future<String> _updateWorld(
    CompanionToolContext ctx, Map<String, dynamic> args) async {
  final id = strArg(args, 'entry_id').trim();
  final value = strArg(args, 'world_content').trim();
  if (id.isEmpty) return 'Error: entry_id is required.';
  if (value.isEmpty) return 'Error: world_content must not be empty.';
  for (final bookId in ctx.chat.persona.worldBookIds ?? const <String>[]) {
    final book = ctx.worldBooks.byId(bookId);
    if (book == null) continue;
    final entry = book.entryById(id);
    if (entry == null) continue;
    if (!entry.aiEditable) {
      return 'Error: that entry is yours to read, not to edit.';
    }
    entry.content = value;
    await ctx.worldBooks.upsertEntry(book.id, entry);
    return 'Entry updated.';
  }
  return 'Error: no entry with that id is editable by you.';
}

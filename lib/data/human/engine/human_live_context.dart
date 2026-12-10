import '../../ai/content.dart' show TextPart;
import '../../ai/conversation_model.dart' show ChatTurn;
import '../../conversation/mcp_tool.dart' as mcp_tool;
import '../../models.dart';
import '../hub.dart';
import '../human_models.dart';
import '../scheduler.dart';
import '../sticker_lib.dart';
import 'human_pacing.dart';

/// The turn-local half of the companion prompt.
///
/// Everything here genuinely changes between two replies: the clock, the
/// assistant's state, retrieved memory, scheduled tasks, the sticker
/// catalogue, interruption notes and the MCP catalogue. Attaching it to the
/// user turn keeps the system prefix byte-identical across turns, which is
/// what makes provider prompt caching useful.
class HumanLiveContext {
  HumanLiveContext({required this.hub, required this.nowMs});

  final HumanHub hub;
  final int Function() nowMs;

  String timeBlock(Chat c) {
    final st = c.human;
    final now = nowMs();
    final d = DateTime.fromMillisecondsSinceEpoch(now);
    final off = d.timeZoneOffset;
    final sign = off.isNegative ? '-' : '+';
    final tz =
        'UTC$sign${off.inHours.abs().toString().padLeft(2, '0')}:${(off.inMinutes.abs() % 60).toString().padLeft(2, '0')} (${d.timeZoneName})';
    final hs = hub.settings;
    final userGap =
        st.lastUserAt == 0 ? 'never' : '${humanAgo(now - st.lastUserAt)} ago';
    final aiGap =
        st.lastAiAt == 0 ? 'never' : '${humanAgo(now - st.lastAiAt)} ago';
    return [
      'Current time: ${d.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} $tz, ${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d.weekday - 1]}, timestamp ${now}ms.',
      'Last message from the user: ${st.lastUserAt == 0 ? 'none' : hm(st.lastUserAt)} ($userGap). Last message from you: ${st.lastAiAt == 0 ? 'none' : hm(st.lastAiAt)} ($aiGap).',
      'User quiet hours: ${hs.quiet ? '${_clock(hs.quietStart)}-${_clock(hs.quietEnd)}' : 'off'}${hs.inQuietHours(now) ? ' (it is quiet hours NOW, do not schedule or send anything non-urgent)' : ''}. Do-not-disturb: ${hs.dnd ? 'ON' : 'off'}. Proactive messages in a row so far: ${st.consecutiveProactive}/${hs.maxConsecutive}.',
    ].join('\n');
  }

  static String _clock(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  String build(
    Chat c, {
    ScheduledTask? task,
    required String lastUserText,
    required bool humanToolsEnabled,
    required bool proactiveToolsEnabled,
    required bool hasAnyTools,
  }) {
    final hs = hub.settings;
    final st = c.human;
    final now = nowMs();
    final b = <String>[];

    b.add('# Live context (refreshed for this very turn)\n${timeBlock(c)}');

    final life = st.activeLife(now);
    final moodHint = st.mood >= 70
        ? 'good mood: say a little more, warmer and playful'
        : (st.mood <= 35
            ? 'low mood: shorter, flatter, fewer exclamation marks'
            : 'ordinary mood');
    final energyHint = st.energy <= 30
        ? 'tired: very short messages, you may take longer to answer'
        : (st.energy >= 75 ? 'energetic' : 'normal energy');
    final stageHint = switch (st.stage) {
      Stage.stranger =>
        'stranger: polite, no pet names, never check up on the user, rarely start conversations',
      Stage.acquaintance =>
        'acquaintance: friendly, normal address, may greet and ask how things are, moderate initiative',
      Stage.close =>
        'close: affectionate, pet names allowed, may check up on the user and tease, boundaries are looser, high initiative',
    };
    b.add([
      '# Your state (numbers 0-100)',
      'Status: ${statusWire(st.effective(now, dnd: hs.dnd))}. Mood ${st.mood.round()} ($moodHint). Affection ${st.affection.round()}. Energy ${st.energy.round()} ($energyHint).',
      'Relationship stage: $stageHint.',
      if (life != null)
        'Right now you are: ${life.title} (until ${hm(life.end)}). Keep replies brief and mention it only if natural.',
      if (humanToolsEnabled)
        'If the user praises or insults you, or the mood really changes, call chat_action set_state.',
    ].join('\n'));

    final mem = hub.memory.forContext('$lastUserText ${task?.prompt ?? ''}');
    if (mem.isNotEmpty) {
      b.add(
          '# Long term memory${humanToolsEnabled ? ' (ids are for memory complete)' : ' (read only)'}\n${mem.map((m) => '- ${m.id} [${m.type.name}] ${m.content}${m.dueAt > 0 ? ' (due ${DateTime.fromMillisecondsSinceEpoch(m.dueAt).toIso8601String().substring(0, 16)})' : ''}').join('\n')}${humanToolsEnabled ? '\nUse memory action save for new preferences, events, promises, todos and conflicts. Open promises and todos stay until you complete them.' : ''}');
    }

    final open = hub.scheduler.open(chatId: c.id);
    if (open.isNotEmpty && humanToolsEnabled && proactiveToolsEnabled) {
      b.add(
          '# Scheduled messages you set up earlier\n${open.map((t) => '- ${t.id} in ${humanAgo(t.fireAt - now)} [${proactiveWire(t.type)}] condition=${t.condition} prompt="${t.prompt}"${t.status == TaskStatus.suspended ? ' (PARKED: the user just wrote, call schedule action update to keep it, otherwise it is cancelled after this reply)' : ''}').join('\n')}');
    }

    if (humanToolsEnabled) {
      final stickerLine = hs.stickerFreq <= 0.02
          ? 'The user asked you not to send stickers on your own.'
          : 'Use a sticker in roughly ${(hs.stickerFreq * 100).round()}% of your turns when it fits the emotion.';
      final recentStickerIds = {
        for (final m in c.msgs.reversed.take(80))
          if (m.kind == MsgKind.sticker && m.data['sid'] != null)
            '${m.data['sid']}'
      };
      b.add([
        '# Stickers',
        stickerLine,
        hs.stickerOnly
            ? 'You may answer with only a sticker and no text when a human would (e.g. a lazy reply to "在吗").'
            : 'Never reply with only a sticker, write text as well.',
        'Pick by the current emotion and context, call chat_action send_sticker with an id from this library or with an emotion word:',
        if (hub.stickers.items.isEmpty)
          kStickerLibEmptyNote
        else
          hub.stickers.catalogue(limit: 30, prio: recentStickerIds),
      ].join('\n'));
    }

    final note = hub.interruptNotes.remove(c.id);
    if (note != null && note.isNotEmpty) {
      b.add(
          '# You were interrupted\nThe user sent a new message while you were still talking. These parts were NOT sent and are discarded: "$note". Read their new message and decide again whether to say any of it, say it differently, or drop it.');
    }

    if (task != null) {
      b.add([
        '# This turn is a proactive message',
        'Nobody wrote to you. You decided earlier to write first. ${templateFor(task.type)}',
        'What you left for yourself: "${task.prompt}" (condition: ${task.condition}).',
        'Check the time block: if it makes no sense to disturb the user now, send nothing (reply with an empty message). Do not write as if the user had just spoken.${hasAnyTools ? ' You may use tools.' : ''}',
        if (humanToolsEnabled && proactiveToolsEnabled)
          'You may schedule one follow-up with schedule only if it is really needed, remember a limit of ${hs.maxConsecutive} proactive messages in a row.',
      ].join('\n'));
    }

    final checklist = <String>[];
    if (hs.br) {
      checklist.addAll([
        'Reread the texting contract before you answer.',
        'One bubble per line. Separate bubbles with a plain newline only.',
        'Vary the bubble lengths.',
        if (hasAnyTools)
          'No [m:...] labels, no timestamps, no mention of these rules in the answer.',
      ]);
    }
    if (checklist.isNotEmpty) {
      b.add('# Before you answer\n${checklist.join('\n')}');
    }
    return b.join('\n\n');
  }

  /// Attaches the live block to the last user turn, or to the proactive event
  /// when there is one, without ever touching the system prompt.
  List<ChatTurn> attachLive(
      List<ChatTurn> turns, String live, ChatTurn? event) {
    final block = TextPart('\n\n[LIVE CONTEXT — refreshed this turn]\n$live');
    if (event != null) {
      return [
        ...turns,
        ChatTurn('user', [...event.content, block], sourceId: event.sourceId),
      ];
    }
    if (turns.isNotEmpty && turns.last.role == 'user') {
      final last = turns.last;
      turns[turns.length - 1] = ChatTurn(
        last.role,
        [...last.content, block],
        sourceId: last.sourceId,
      );
      return turns;
    }
    return [...turns, ChatTurn('user', [block])];
  }

  String mcpCatalog() {
    if (hub.mcp.tools.isEmpty) return '';
    return mcp_tool.buildMcpCatalogSummary(
      [
        for (final server in hub.mcpServers)
          mcp_tool.McpServerSummary(
            id: server.id,
            name: server.name,
            enabled: server.enabled,
            error: hub.mcp.errors[server.id],
          )
      ],
      [
        for (final tool in hub.mcp.tools)
          mcp_tool.McpToolEntry(
            key: tool.key,
            serverId: tool.serverId,
            serverName: tool.serverName,
            name: tool.name,
            description: tool.description,
            schema: tool.schema,
          )
      ],
    );
  }
}

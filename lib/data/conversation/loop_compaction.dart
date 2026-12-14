import 'dart:math' as math;

import '../ai/content.dart';
import '../ai/conversation_model.dart';

const kMicroCompactToolChars = 48000;
const kMicroCompactFoldThreshold = 800;

class MicroCompactionReport {
  const MicroCompactionReport({
    required this.turns,
    required this.foldedResults,
    required this.savedChars,
  });

  final List<ChatTurn> turns;
  final int foldedResults;
  final int savedChars;

  bool get changed => foldedResults > 0;
}

/// Stage-1, zero-LLM compaction for tool output still in flight.
///
/// The newest [keepRecentRounds] tool-result turns stay byte-identical. Older
/// results above [foldAbove] are replaced by a head summary. Call ids, names,
/// roles and ordering are preserved so every protocol still sees a valid
/// assistant/tool pairing.
MicroCompactionReport microCompactInFlight(
  List<ChatTurn> turns, {
  int? contextWindowTokens,
  int keepRecentRounds = 2,
  int foldAbove = kMicroCompactFoldThreshold,
  int hardTriggerChars = kMicroCompactToolChars,
}) {
  if (turns.isEmpty) {
    return MicroCompactionReport(
      turns: turns,
      foldedResults: 0,
      savedChars: 0,
    );
  }

  var totalChars = 0;
  for (final turn in turns) {
    for (final part in turn.content) {
      switch (part) {
        case TextPart(:final text):
          totalChars += text.length;
        case ToolResultPart(:final result):
          totalChars += result.length;
        case ReasoningPart(:final text):
          totalChars += text.length;
        default:
          break;
      }
    }
  }
  final contextTrigger =
      contextWindowTokens == null || contextWindowTokens <= 0
          ? hardTriggerChars
          : math.min(
              hardTriggerChars,
              math.max(1, (contextWindowTokens * 4 * 0.65).round()),
            );
  if (totalChars < contextTrigger) {
    return MicroCompactionReport(
      turns: turns,
      foldedResults: 0,
      savedChars: 0,
    );
  }

  final toolTurns = <int>[
    for (var i = 0; i < turns.length; i++)
      if (turns[i].content.any((part) => part is ToolResultPart)) i,
  ];
  if (toolTurns.length <= keepRecentRounds) {
    return MicroCompactionReport(
      turns: turns,
      foldedResults: 0,
      savedChars: 0,
    );
  }

  final cutoff = toolTurns.length - keepRecentRounds;
  final foldIndexes = toolTurns.take(cutoff).toSet();
  var folded = 0;
  var saved = 0;
  final rebuilt = <ChatTurn>[];
  for (var i = 0; i < turns.length; i++) {
    final turn = turns[i];
    if (!foldIndexes.contains(i)) {
      rebuilt.add(turn);
      continue;
    }
    var touched = false;
    final content = <ContentPart>[];
    for (final part in turn.content) {
      if (part is ToolResultPart &&
          part.result.length > foldAbove &&
          !part.result.contains('[folded earlier tool output]')) {
        final head = part.result.substring(
          0,
          math.min(200, part.result.length),
        );
        final text = [
          '[folded earlier tool output]',
          '${part.name}: ${part.result.length} chars',
          head,
        ].join('\n');
        saved += part.result.length - text.length;
        folded++;
        touched = true;
        content.add(ToolResultPart(
          callId: part.callId,
          name: part.name,
          result: text,
          isError: part.isError,
        ));
      } else {
        content.add(part);
      }
    }
    rebuilt.add(touched
        ? ChatTurn(turn.role, content, sourceId: turn.sourceId)
        : turn);
  }
  if (folded == 0) {
    return MicroCompactionReport(
      turns: turns,
      foldedResults: 0,
      savedChars: 0,
    );
  }
  return MicroCompactionReport(
    turns: rebuilt,
    foldedResults: folded,
    savedChars: saved,
  );
}

/// Rebuilt storage history first, then the assistant/tool turns produced by
/// this loop. Keeping the in-flight tail is what prevents the old
/// "compaction makes the model forget the tool it just ran" bug.
List<ChatTurn> mergeCompactedHistory(
  List<ChatTurn> rebuilt,
  List<ChatTurn> inFlight,
) =>
    [...rebuilt, ...inFlight];

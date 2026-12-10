import 'reply_tool.dart';

typedef ClockSnapshot = ({
  int nowMs,
  int lastUserAt,
  int lastAiAt,
}) Function();

/// The shared `get_time` base tool.
///
/// It reads one clock snapshot per call so the model sees the same moment in
/// both the timestamp and the conversation recency lines.
HTool clockTool(ClockSnapshot clock) => HTool(
      'get_time',
      'Current date, time, time zone and the unix timestamp. Call it before '
      'anything that depends on the current moment.',
      {},
      (_) async {
        final (:nowMs, :lastUserAt, :lastAiAt) = clock();
        final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
        final offset = now.timeZoneOffset;
        final sign = offset.isNegative ? '-' : '+';
        final tz = 'UTC$sign${_two(offset.inHours.abs())}:'
            '${_two(offset.inMinutes.abs() % 60)} (${now.timeZoneName})';
        final weekday =
            const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
                [now.weekday - 1];
        return [
          'Current time: '
              '${now.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} '
              '$tz, $weekday, timestamp ${nowMs}ms.',
          'Last message from the user: ${_messageTime(lastUserAt)}. '
              'Last message from you: ${_messageTime(lastAiAt)}.',
        ].join('\n');
      },
    );

String _two(int number) => number.toString().padLeft(2, '0');

String _messageTime(int ms) {
  if (ms == 0) return 'none';
  final date = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_two(date.hour)}:${_two(date.minute)}';
}

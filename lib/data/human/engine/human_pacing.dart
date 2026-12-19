import 'dart:async';
import 'dart:math';

import '../../conversation/reply_run.dart';

bool _wide(int r) =>
    (r >= 0x3000 && r <= 0x9FFF) ||
    (r >= 0xF900 && r <= 0xFAFF) ||
    (r >= 0xFF00 && r <= 0xFFEF);

/// Estimates typing duration proportional to bubble length.
int typingMs(String text, {Random? random, double spread = 0.2}) {
  var w = 0.0;
  for (final r in text.runes) {
    w += _wide(r) ? 1 : 0.5;
  }
  if (w <= 0) return 0;
  final r = random ?? Random();
  final f = 1 - spread + r.nextDouble() * spread * 2;
  return min(12000, max(500, (w / 8 * f * 1000).round()));
}

String humanAgo(int ms) {
  if (ms < 0) return 'just now';
  final m = ms ~/ 60000;
  if (m < 1) return '${ms ~/ 1000}s';
  if (m < 90) return '${m}min';
  final h = m ~/ 60;
  if (h < 48) return '${h}h ${m % 60}min';
  return '${h ~/ 24}d ${h % 24}h';
}

Future<void> humanSleep(ConversationRun run, int ms) {
  if (ms <= 0 || run.interrupted) return Future.value();
  final c = Completer<void>();
  final timer = Timer(Duration(milliseconds: ms), () {
    if (!c.isCompleted) c.complete();
  });
  void wake() {
    timer.cancel();
    if (!c.isCompleted) c.complete();
  }

  run.pacingWaiters.add(wake);
  run.token.addListener(wake);
  return c.future.whenComplete(() {
    run.pacingWaiters.remove(wake);
    run.token.removeListener(wake);
  });
}

double humanDice(String a, String b) {
  Set<String> grams(String s) {
    final t = s.toLowerCase().replaceAll(_spacing, '');
    if (t.length < 2) return {t};
    return {for (var i = 0; i + 1 < t.length; i++) t.substring(i, i + 2)};
  }

  final x = grams(a), y = grams(b);
  if (x.isEmpty || y.isEmpty) return 0;
  return 2 * x.intersection(y).length / (x.length + y.length);
}

/// Pause before the next bubble (fixed or proportional to length).
int humanBubblePause(
  String text, {
  required bool fixed,
  int fixedMs = 600,
  int maxMs = 8000,
}) {
  final base = fixed ? fixedMs : fixedMs + text.runes.length * 24;
  return base.clamp(0, maxMs);
}

final _strayBreakTag =
    RegExp(r'<i-br(?:[_\s/-]*(?:ms|\d{1,12}))*\s*/?>', caseSensitive: false);

final _historyLabel = RegExp(r'^[ \t]*\[\d+(?: \d{2}:\d{2})?\](?:[ \t]+|$)');

/// Cleans stray history id prefixes or hallucinated break tags before display.
String cleanBubble(String text) {
  final lines = text
      .replaceAll(_strayBreakTag, '')
      .replaceAllMapped(
          _marker, (_) => '')
      .replaceAllMapped(
          _timeLabel,
          (_) => '')
      .split('\n');
  final out = <String>[];
  var inCode = false;
  for (final line in lines) {
    if (_codeFence.hasMatch(line)) {
      inCode = !inCode;
      out.add(line.trim());
      continue;
    }
    out.add(inCode
        ? line
        : line
            .replaceFirst(_historyLabel, '')
            .replaceAll(_spaces, ' '));
  }
  return out.join('\n').replaceAll(_blankLines, '\n\n').trim();
}

final _spacing = RegExp(r'\s+');
final _marker = RegExp(r'[<\[]m:[^\n<>[\]]{0,40}[>\]][ \t]?');
final _timeLabel = RegExp(r'^[ \t]*m:\w{1,16}[ \t]+\d{1,2}:\d{2}[ \t]*',
              multiLine: true);
final _codeFence = RegExp(r'^\s*```');
final _spaces = RegExp(r'[ \t]{2,}');
final _blankLines = RegExp(r'\n{3,}');

import 'dart:async';
import 'dart:math';

import '../../conversation/reply_run.dart';
import 'br_parser.dart';

// a cjk char is one keystroke worth, a latin letter about half, so an english
// bubble does not read as ten times the typing of a chinese one
bool _wide(int r) =>
    (r >= 0x3000 && r <= 0x9FFF) ||
    (r >= 0xF900 && r <= 0xFAFF) ||
    (r >= 0xFF00 && r <= 0xFFEF);

// typing a bubble out costs time proportional to its length at a phone
// keyboard pace, the cap keeps one enormous bubble from stalling the whole
// timeline and the floor keeps a two char bubble from flashing by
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

String shortId(String id) => id.length <= 6 ? id : id.substring(id.length - 6);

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
  if (ms <= 0 || run.cancelled) return Future.value();
  final c = Completer<void>();
  final timer = Timer(Duration(milliseconds: ms), () {
    if (!c.isCompleted) c.complete();
  });
  void wake() {
    timer.cancel();
    if (!c.isCompleted) c.complete();
  }

  run.token.addListener(wake);
  return c.future.whenComplete(() => run.token.removeListener(wake));
}

double humanDice(String a, String b) {
  Set<String> grams(String s) {
    final t = s.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (t.length < 2) return {t};
    return {for (var i = 0; i + 1 < t.length; i++) t.substring(i, i + 2)};
  }

  final x = grams(a), y = grams(b);
  if (x.isEmpty || y.isEmpty) return 0;
  return 2 * x.intersection(y).length / (x.length + y.length);
}

/// Pause before the next bubble. The model no longer supplies timing: the
/// engine estimates from the bubble's length, or uses the configured fixed
/// gap. The result is still subject to the caller's pace scale and jitter.
int humanBubblePause(
  String text, {
  required bool fixed,
  int fixedMs = 600,
  int maxMs = 8000,
}) {
  final base = fixed ? fixedMs : fixedMs + text.runes.length * 24;
  return base.clamp(0, maxMs);
}

/// What a bubble may never contain, before any style is applied: a break tag
/// the parser let through, and the `[m:abc123 14:02]` ids the model keeps
/// copying out of its own history into the answer, usually as a speaker label.
String cleanBubble(String text) {
  final lines = stripBrTags(text)
      .replaceAllMapped(
          RegExp(r'[<\[]m:[^\n<>[\]]{0,40}[>\]][ \t]?'), (_) => '')
      .replaceAllMapped(
          RegExp(r'^[ \t]*m:\w{1,16}[ \t]+\d{1,2}:\d{2}[ \t]*',
              multiLine: true),
          (_) => '')
      .split('\n');
  final out = <String>[];
  var inCode = false;
  for (final line in lines) {
    if (RegExp(r'^\s*```').hasMatch(line)) {
      inCode = !inCode;
      out.add(line.trim());
      continue;
    }
    // prose gets the tidying, code keeps its own spacing
    out.add(inCode ? line : line.replaceAll(RegExp(r'[ \t]{2,}'), ' '));
  }
  return out
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

/// True when [text] carries an unclosed ``` fence anywhere in it, or is
/// entirely inside one. The punctuation passes and the space collapsing are
/// prose shaping; neither may touch a code block.
bool inFence(String text) {
  var fence = false;
  for (final line in text.split('\n')) {
    if (RegExp(r'^\s*```').hasMatch(line)) fence = !fence;
  }
  return fence;
}

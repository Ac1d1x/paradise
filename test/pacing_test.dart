import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/engine/human_pacing.dart';

// the pacing knobs decide how long the reader waits, a regression here is
// felt on every message so the boundaries are pinned down
void main() {
  test('typingMs scales with cjk full width and latin half width', () {
    final r = Random(7);
    // eight cjk chars is one second of keyboard work at the base pace
    expect(typingMs('一二三四五六七八', random: r, spread: 0), 1000);
    // a latin letter counts half, so sixteen of them cost the same
    expect(typingMs('abcdefghijklmnop', random: r, spread: 0), 1000);
    // the floor keeps a two char bubble from flashing by
    expect(typingMs('好', random: r, spread: 0), 500);
    // the cap keeps an enormous bubble from stalling the timeline
    expect(typingMs('字' * 500, random: r, spread: 0), 12000);
    expect(typingMs('', random: r), 0);
  });
}

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/tokenizer.dart';
import 'package:paradise/ui/bubble.dart';

void main() {
  test('token estimates preserve Unicode code points and boundaries', () {
    final old = RegExp(r'[\u3000-\u303f\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uff00-\uffef]');
    for (final text in ['A😀𠀋中文', '。ａｂ', String.fromCharCodes(List.generate(65536, (i) => i))]) {
      final cjk = text.runes.where((r) => old.hasMatch(String.fromCharCode(r))).length;
      expect(estimateTokens(text), (cjk + (text.runes.length - cjk) / 3.6).ceil());
    }
  });

  test('only gradient bubbles follow scroll and height invalidates paint', () {
    final scroll = ValueNotifier(0);
    BubblePainter painter(int last, double height) => BubblePainter(out: true,
        tail: true, topNear: false, radius: 10, colors: [const Color(0x00000000), Color(last)],
        keyOf: GlobalKey(), screenH: height, repaint: scroll);
    final flat = painter(0, 400);
    var paints = 0;
    flat.addListener(() => paints++);
    scroll.value++;
    expect(paints, 0);
    painter(1, 400).addListener(() => paints++);
    scroll.value++;
    expect(paints, 1);
    expect(flat.shouldRepaint(painter(0, 400)), isFalse);
    expect(flat.shouldRepaint(painter(0, 500)), isTrue);
    scroll.dispose();
  });
}

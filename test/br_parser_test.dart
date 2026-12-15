import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/engine/bubble_splitter.dart';
import 'package:paradise/data/human/engine/human_pacing.dart';

List<String> _feed(String raw,
    {int chunk = 1, bool enabled = true, int autoSplitChars = 0}) {
  final splitter =
      BubbleSplitter(enabled: enabled, autoSplitChars: autoSplitChars);
  final out = <String>[];
  for (var i = 0; i < raw.length; i += chunk) {
    final end = (i + chunk < raw.length) ? i + chunk : raw.length;
    out.addAll(splitter.push(raw.substring(i, end)));
  }
  out.addAll(splitter.finish());
  return out;
}

void main() {
  group('BubbleSplitter', () {
    test('splits plain newlines character-by-character and in chunks', () {
      const sample = '早上好\n今天心情怎么样？\n陪我聊会天吧';
      for (final size in [1, 2, 5, sample.length]) {
        expect(_feed(sample, chunk: size),
            ['早上好', '今天心情怎么样？', '陪我聊会天吧']);
      }
    });

    test('disabled mode keeps the entire reply as one bubble', () {
      expect(
        _feed('第一句\n第二句\n第三句', enabled: false, autoSplitChars: 5),
        ['第一句\n第二句\n第三句'],
      );
    });

    test('preserves fenced code blocks and inline code intact', () {
      const reply = '给你一段代码：\n```dart\nvoid main() {\n  print("hi");\n}\n```\n试试看';
      expect(_feed(reply, chunk: 3), [
        '给你一段代码：',
        '```dart\nvoid main() {\n  print("hi");\n}\n```',
        '试试看',
      ]);
    });

    test('keeps markdown tables together in one bubble', () {
      const reply = '对比如下：\n| A | B |\n| - | - |\n| 1 | 2 |\n看懂了吗';
      expect(_feed(reply, chunk: 2), [
        '对比如下：',
        '| A | B |\n| - | - |\n| 1 | 2 |',
        '看懂了吗',
      ]);
    });

    test('keeps markdown lists and blockquotes intact', () {
      const reply = '待办清单：\n- 买咖啡\n- 写周报\n1. 先吃饭\n> 记得休息\n好吗';
      expect(_feed(reply, chunk: 3), [
        '待办清单：',
        '- 买咖啡\n- 写周报\n1. 先吃饭\n> 记得休息',
        '好吗',
      ]);
    });

    test('extracts inline sticker tokens into standalone segments', () {
      const reply = '太好笑了 [sticker: laugh] 真的假的\n[sticker: hug]';
      expect(_feed(reply, chunk: 4), [
        '太好笑了',
        '[sticker: laugh]',
        '真的假的',
        '[sticker: hug]',
      ]);
    });

    test('autoSplitChars cuts long single-paragraph prose at sentence boundaries',
        () {
      const long =
          '这是一段非常非常长的连续回复句子，用来测试当模型一口气写很多字却不换行时，拆分器会在合适的地方自动切开。第二句应该会被分到下一个气泡里。';
      final parts = _feed(long, chunk: 4, autoSplitChars: 30);
      expect(parts.length, greaterThanOrEqualTo(2));
      expect(parts.join(), contains('第二句应该会被分到下一个气泡里。'));
    });

    test('abort discards pending tail and release emits partial text once', () {
      final s1 = BubbleSplitter();
      expect(s1.push('未完成的气泡'), isEmpty);
      expect(s1.abort(), '未完成的气泡');
      expect(s1.finish(), isEmpty);

      final s2 = BubbleSplitter();
      expect(s2.push('断网前的一半'), isEmpty);
      expect(s2.release(), ['断网前的一半']);
      expect(s2.finish(), isEmpty);
    });

    test('resetForNextPass clears open code fence from an earlier pass', () {
      final s = BubbleSplitter();
      s.push('```dart\nunclosed');
      expect(s.inCode, isTrue);
      s.resetForNextPass();
      expect(s.inCode, isFalse);
      expect(s.push('a\nb'), ['a']);
      expect(s.finish(), ['b']);
    });

    test('splitBubbleText splits finished text without timing', () {
      expect(splitBubbleText('hi\nthere'), ['hi', 'there']);
    });

    test('cleanBubble strips leaked message id prefixes and stray break tags',
        () {
      expect(cleanBubble('[m:abc123 14:02] 你好<i-br_500>世界'), '你好世界');
      expect(cleanBubble('m:abc123 9:05 hi'), 'hi');
    });
  });
}

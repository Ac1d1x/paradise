import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/ui/workspace/preview_kind.dart';

// code the model sends has to arrive whole. These pin the three places a code
// block used to be cut apart by the bubble cleaner.
void main() {
  group('cleanBubble keeps code', () {
    test('indentation inside a fence is not collapsed', () {
      final src = '```python\nif a:\n    return b\n```';
      expect(cleanBubble(src), contains('\n    return b'));
    });

    test('prose spacing is still collapsed outside a fence', () {
      expect(cleanBubble('你好    世界'), '你好 世界');
    });

    test('a closed fence stops the exemption', () {
      final got = cleanBubble('```\ncode  kept\n```\n散文    收紧');
      expect(got, contains('code  kept'));
      expect(got, contains('散文 收紧'));
    });
  });

  group('preview kinds for sent documents', () {
    test('html and svg route to the rendered preview', () {
      expect(previewKindFor('page.html'), PreviewKind.html);
      expect(previewKindFor('page.htm'), PreviewKind.html);
      expect(previewKindFor('icon.svg'), PreviewKind.html);
    });
  });
}


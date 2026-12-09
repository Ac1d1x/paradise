import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/workspace/file_diff.dart';

/// The diff formatter survives the retirement of the legacy host file tools;
/// apply_patch still uses it for every reviewed write.
void main() {
  test('an unchanged file has no diff', () {
    expect(unifiedDiff('a\nb', 'a\nb', 'f'), isEmpty);
  });

  test('a single line change is one hunk', () {
    final d = unifiedDiff('a\nb\nc\nd\ne\nf\ng\nh', 'a\nb\nc\nD\ne\nf\ng\nh', 'f');
    expect(d, contains('-d'));
    expect(d, contains('+D'));
    expect(d, contains('@@'));
    expect(d, contains(' c'));
    expect(d, isNot(contains('-a')));
  });

  test('two far apart changes make two hunks', () {
    final before = List.generate(40, (i) => 'line $i').join('\n');
    final after =
        before.replaceFirst('line 2', 'LINE 2').replaceFirst('line 35', 'LINE 35');
    final d = unifiedDiff(before, after, 'f');
    expect(RegExp(r'^@@', multiLine: true).allMatches(d).length, 2);
  });

  test('counts line up', () {
    expect(diffCounts('a\nb\nc', 'a\nx\ny\nc'), (added: 2, removed: 1));
    expect(diffCounts('a', 'a'), (added: 0, removed: 0));
  });

  test('a huge change truncates instead of printing everything', () {
    final before = List.generate(5000, (i) => 'a$i').join('\n');
    final after = List.generate(5000, (i) => 'b$i').join('\n');
    final d = unifiedDiff(before, after, 'f');
    expect(d, contains('diff truncated'));
    expect(d.length, lessThan(40000));
  });

  test('crlf does not print a carriage return', () {
    final d = unifiedDiff('a\r\nb', 'a\r\nc', 'f');
    expect(d.contains('\r'), isFalse);
  });
}

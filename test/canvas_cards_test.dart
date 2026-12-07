import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/core/theme.dart';
import 'package:paradise/data/models.dart' show Msg, MsgKind;
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/gen/l10n_en.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/bubble.dart';
import 'package:paradise/ui/canvas_cards.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({'chats': '[]'});
  L10n.sync(AppLocalizationsEn());

  Future<Store> store() async => Store.load();

  Widget wrap(Store st, Widget child) => MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: StoreScope(
          store: st,
          child: ThemeScope(
            controller: themeCtl,
            child: MediaQuery(data: const MediaQueryData(), child: child),
          ),
        ),
      );

  testWidgets('a valid math card renders display math and reports its height',
      (tester) async {
    final st = await store();
    final heights = <double>[];
    await tester.pumpWidget(wrap(
      st,
      CanvasCard(
        source: r'$$\int_0^\infty e^{-x}\,dx = 1$$',
        latex: true,
        onFailed: (error) => fail(error),
        onHeight: heights.add,
      ),
    ));
    final math = find.byType(Math);
    expect(tester.widget<Math>(math).mathStyle, MathStyle.display);
    expect(tester.getSize(math).height, greaterThan(0));
    expect(heights.single, closeTo(tester.getSize(math).height + 12, 0.01));
    expect(find.byType(CanvasNotice), findsNothing);
  });

  testWidgets('invalid math reports once per source and recovers after an edit',
      (tester) async {
    final st = await store();
    final errors = <String>[];
    final heights = <double>[];
    const invalid = r'\notARealCommand';
    Future<void> render(String source) => tester.pumpWidget(wrap(
          st,
          MathDoc(
            source: source,
            align: CardAlign.center,
            onFailed: errors.add,
            onHeight: heights.add,
          ),
        ));

    await render(invalid);
    await render(invalid);
    expect(errors.single, contains('Undefined control sequence'));
    expect(find.byType(CanvasNotice), findsOneWidget);
    expect(heights, isEmpty);

    await render('E = mc^2');
    expect(find.byType(CanvasNotice), findsNothing);
    expect(heights, hasLength(1));
    await render(r'\frac{1}{');
    expect(find.byType(CanvasNotice), findsOneWidget);
    expect(errors, hasLength(2));
  });

  testWidgets('historical drawings show a notice and still open their menu',
      (tester) async {
    final st = await store();
    final message = Msg(
      id: 'drawing',
      out: false,
      text: '',
      time: 1,
      kind: MsgKind.latex,
      data: {'cetz': true, 'source': 'circle((0, 0), radius: 1)'},
    );
    Rect? menuAnchor;
    await tester.pumpWidget(wrap(
      st,
      BubbleView(
        msg: message,
        tail: true,
        topNear: false,
        maxWidth: 300,
        onLongPress: (rect) => menuAnchor = rect,
      ),
    ));
    final notice = find.byType(CanvasNotice);
    expect(notice, findsOneWidget);
    expect(find.byType(MathDoc), findsNothing);
    expect(find.byType(HtmlDoc), findsNothing);
    await tester.longPress(notice);
    expect(menuAnchor, isNotNull);
    expect(message.data['renderError'], isNull);
  });

  testWidgets('Markdown math uses inline and display styles with raw fallback',
      (tester) async {
    final st = await store();
    await tester.pumpWidget(wrap(
      st,
      Builder(
          builder: (context) => Column(
                  children: mdBlocks(
                context,
                r'Inline $x^2$ and $\notARealCommand$; display $$\frac{a}{b}$$',
                const TextStyle(fontSize: 14, color: Colors.black),
                Colors.white,
                Colors.blue,
                0,
              ))),
    ));
    final styles = tester
        .widgetList<Math>(find.byType(Math))
        .map((math) => math.mathStyle);
    expect(styles, [MathStyle.text, MathStyle.text, MathStyle.display]);
    expect(find.text(r'$\notARealCommand$'), findsOneWidget);
  });

  testWidgets('a html card does not crash when no webview is available',
      (t) async {
    // The tester has no webview platform implementation, so the card must
    // fail quietly (notice) rather than throw or dump the raw markup.
    final st = await store();
    await t.pumpWidget(
        wrap(st, CanvasCard(source: '<p>hello card</p>', latex: false)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.textContaining('<p>hello card</p>', findRichText: true),
        findsNothing);
  });

  test("delimiters a model wraps around formulas are stripped", () {
    final doc = MathDoc(source: '', align: CardAlign.center, onFailed: (_) {});
    expect(doc.strip(r'$$E=mc^2$$'), 'E=mc^2');
    expect(doc.strip(r'\[E=mc^2\]'), 'E=mc^2');
    expect(doc.strip(r'$E=mc^2$'), 'E=mc^2');
    expect(doc.strip('E=mc^2'), 'E=mc^2');
  });

  test('TikZ drawing code is told apart from real math', () {
    expect(
        looksLikeTikz(
            r'\begin{tikzpicture}\draw (0,0)--(1,1);\end{tikzpicture}'),
        isTrue);
    expect(looksLikeTikz(r'\draw[red,thick] (0,0) -- (1,1);'), isTrue);
    expect(looksLikeTikz(r'\node at (0,0) {hi};'), isTrue);
    expect(looksLikeTikz(r'\fill[blue] (0,0) circle (1);'), isTrue);
    expect(looksLikeTikz(r'\foreach \i in {1,...,3} { \draw (0,0)--(\i,1); }'),
        isTrue);
    expect(looksLikeTikz(r'\begin{axis}\addplot {x^2};\end{axis}'), isTrue);

    // ordinary formulas must never be misread as drawings
    expect(looksLikeTikz(r'E = mc^2'), isFalse);
    expect(looksLikeTikz(r'\int_0^\infty e^{-x}\,dx = \frac{\sqrt{\pi}}{2}'),
        isFalse);
    expect(looksLikeTikz(r'\begin{aligned} a &= b \\ c &= d \end{aligned}'),
        isFalse);
    expect(looksLikeTikz(r'\begin{pmatrix} 1 & 0 \\ 0 & 1 \end{pmatrix}'),
        isFalse);
    expect(looksLikeTikz(r'\colorbox{yellow}{$x^2$}'), isFalse);
  });

  test('a render failure is recorded on the message and reaches the transcript',
      () async {
    final st = await Store.load();
    final c = st.createChat('A', 'p');
    final m =
        st.humanSay(c, 'see', kind: MsgKind.latex, data: {'source': r'E=mc^2'});
    expect(st.humanDescribe(m), isNot(contains('FAILED')));
    st.canvasRenderFailed(
        c, m, 'KaTeX parse error: Undefined control sequence');
    expect(m.data['renderError'], contains('Undefined control sequence'));
    final described = st.humanDescribe(m);
    expect(described, contains('FAILED'));
    expect(described, contains('Undefined control sequence'));
    // a repeat of the same failure does not spam the change log
    st.canvasRenderFailed(
        c, m, 'KaTeX parse error: Undefined control sequence');
  });
}

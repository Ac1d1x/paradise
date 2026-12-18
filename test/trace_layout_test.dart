import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paradise/core/theme.dart';
import 'package:paradise/core/ui_kit.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/ui/trace_view.dart';

// Where the step row actually starts on screen. The header keeps its own rail
// indent, the body of an open step does not, and both are pinned by measured
// coordinates rather than by eye.

Future<void> settle(WidgetTester t, [int ms = 400]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// The left edge of a widget on screen, the thing the eye actually lines up.
double leftOf(WidgetTester t, Finder finder) {
  final box = t.renderObject<RenderBox>(finder);
  return box.localToGlobal(Offset.zero).dx;
}

Widget wrap(Widget child) => ThemeScope(controller: themeCtl, child: Directionality(textDirection: TextDirection.ltr, child: MediaQuery(data: const MediaQueryData(), child: child)));

Msg think({String body = 'a long reason', String state = 'ok', int ms = 1200}) => Msg(
      id: 't1',
      out: false,
      text: '',
      time: 1,
      service: true,
      kind: MsgKind.trace,
      data: {'type': 'think', 'body': body, 't0': 0, 'state': state, 'ms': ms},
    );

Msg tool({String name = 'web_search', String state = 'ok', int ms = 1500, Map<String, dynamic>? args, String result = ''}) {
  final m = Msg(id: 'r1', out: false, text: '', time: 1, service: true, kind: MsgKind.trace);
  m.data.addAll({
    'type': 'tool',
    'tool': name,
    'args': args ?? const {'query': 'flutter'},
    'result': result,
    't0': 0,
    'state': state,
    'ms': ms,
  });
  return m;
}

void main() {
  testWidgets('the header keeps the rail indent it shipped with', (t) async {
    t.view.physicalSize = const Size(1080, 2200);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);

    await t.pumpWidget(wrap(TraceView(msg: think(), titleKey: const Key('stepTitle'), panelKey: const Key('stepPanel'))));
    await settle(t);

    // 12 of row padding, 26 of rail column, 9 of gap
    expect(leftOf(t, find.byKey(const Key('stepTitle'))), 47.0);
    // and collapsed there is no body at all
    expect(find.byKey(const Key('stepPanel')), findsNothing);
  });

  testWidgets('an opened body starts at the row, not past the icon', (t) async {
    t.view.physicalSize = const Size(1080, 2200);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);

    await t.pumpWidget(wrap(TraceView(msg: think(), titleKey: const Key('stepTitle'), panelKey: const Key('stepPanel'))));
    await settle(t);
    await t.tap(find.byKey(const Key('stepTitle')));
    await settle(t, 600);

    // the title is untouched at 47, the body comes back to the row's own 12 so
    // an open step uses the width the icon column was taking
    expect(leftOf(t, find.byKey(const Key('stepTitle'))), 47.0);
    expect(leftOf(t, find.byKey(const Key('stepPanel'))), 12.0);
    // and the text itself lines up under the title, sharing the same column
    expect(
      leftOf(
        t,
        find.descendant(
          of: find.byKey(const Key('stepPanel')),
          matching: find.byType(RichText),
        ),
      ),
      47.0,
    );
  });

  testWidgets('a running step opens by itself and folds when it lands', (t) async {
    t.view.physicalSize = const Size(1080, 2200);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);

    final running = think(state: 'run', ms: 0)..data['state'] = 'run';
    await t.pumpWidget(wrap(TraceView(msg: running, panelKey: const Key('stepPanel'))));
    await settle(t);
    // the preview shows without a tap, that is the whole point of the switch
    expect(find.byKey(const Key('stepPanel')), findsOneWidget);

    // the row is a different Msg when the step closes, like a fresh message
    await t.pumpWidget(wrap(TraceView(msg: think(), panelKey: const Key('stepPanel'))));
    await settle(t, 600);
    expect(find.byKey(const Key('stepPanel')), findsNothing);
  });

  testWidgets('a running preview chases the tail until the reader scrolls', (t) async {
    t.view.physicalSize = const Size(1080, 2200);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);

    final body = 'word ' * 400; // long enough to overflow the running preview
    await t.pumpWidget(wrap(TraceView(msg: think(body: body, state: 'run'), panelKey: const Key('stepPanel'))));
    await settle(t);

    final preview = find.descendant(of: find.byKey(const Key('stepPanel')), matching: find.byType(SingleChildScrollView));
    final position = t.state<ScrollableState>(find.descendant(of: find.byKey(const Key('stepPanel')), matching: find.byType(Scrollable))).position;
    // the chase has the tail on screen before the reader does anything
    expect(position.pixels, closeTo(position.maxScrollExtent, 1));

    // a hand scrolls up to read the beginning; the chase must yield and let
    // the offset stay, not drag it back down on every running tick
    await t.drag(preview, const Offset(0, 300));
    await settle(t);
    final parked = position.pixels;
    expect(parked, lessThan(position.maxScrollExtent - 100));
    await settle(t, 600);
    expect(position.pixels, closeTo(parked, 1));

    // landing back on the tail hands control straight back
    await t.drag(preview, const Offset(0, -600));
    await settle(t, 400);
    expect(position.pixels, closeTo(position.maxScrollExtent, 1));
  });

  group('presentation', () {
    testWidgets('a day row paints its title from the palette, not white',
        (t) async {
      t.view.physicalSize = const Size(1080, 2200);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);

      await t.pumpWidget(wrap(TraceView(
          msg: think(), titleKey: const Key('stepTitle'))));
      await settle(t);

      final text = t.widget<Text>(find.byKey(const Key('stepTitle')));
      expect(text.style?.color, Pal.day.title);
      expect(text.style?.color, isNot(const Color(0xFFFFFFFF)));
      expect(
        find.byWidgetPredicate((w) => w is TgIcon && w.ic == Ic.bulb),
        findsOneWidget,
      );
    });

    testWidgets('a finished tool shows its glyph and duration, a failed one says so',
        (t) async {
      t.view.physicalSize = const Size(1080, 2200);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);

      await t.pumpWidget(wrap(TraceView(msg: tool())));
      await settle(t);
      expect(
        find.byWidgetPredicate((w) => w is TgIcon && w.ic == Ic.search),
        findsOneWidget,
      );
      expect(find.text('1.5s'), findsOneWidget);

      await t.pumpWidget(wrap(TraceView(msg: tool(state: 'err', ms: 800))));
      await settle(t, 600);
      expect(find.text('Failed'), findsOneWidget);
    });

    testWidgets('a running tool shows the typing indicator', (t) async {
      t.view.physicalSize = const Size(1080, 2200);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);

      await t.pumpWidget(wrap(TraceView(msg: tool(state: 'run'))));
      await settle(t);
      expect(find.byType(TypingDots), findsOneWidget);
    });
  });
}

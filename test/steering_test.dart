import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/core/ui_kit.dart';
import 'package:paradise/data/conversation/reply_run.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/human/engine/human_pacing.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/l10n/gen/l10n.dart';
import 'package:paradise/ui/input_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sending while a tool loop is steerable queues instead of cancelling',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    final chat = store.createChat('Steering', '');
    final run = ConversationRun()..steerable = true;
    store.debugSetActiveRun(chat, run);

    final sleep = humanSleep(run, 60000);
    store.send(chat, 'change of plan');
    await sleep.timeout(const Duration(seconds: 1));

    expect(store.busy(chat), isTrue);
    expect(run.steeringQueue, ['change of plan']);
    expect(chat.msgs.last.out, isTrue);
    expect(chat.msgs.last.text, 'change of plan');
    expect(chat.msgs.last.state, St.sending);

    store.debugSetActiveRun(chat, null);
  });

  test('plain regenerate and retry cannot mutate a busy transcript', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    addTearDown(store.shutdownForReplace);
    store.human!.settings.enabled = false;
    final chat = store.createChat('A', '');
    final failed = store.addOut(chat, text: 'failed')..state = St.failed;
    final response = Msg(id: 'old', out: false, text: 'keep', time: 1);
    chat.msgs.add(response);
    final owner = ConversationRun();
    store.debugSetActiveRun(chat, owner);
    store.regenerate(chat);
    store.retry(chat, failed);
    expect(store.debugActiveRun(chat), same(owner));
    expect(chat.msgs, [failed, response]);
    expect(failed.state, St.failed);
  });

  test('only IDs consumed by the last steering poll are read', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.load();
    addTearDown(store.shutdownForReplace);
    final chat = store.createChat('A', '');
    final run = ConversationRun()..steerable = true;
    store.debugSetActiveRun(chat, run);
    store.send(chat, 'accepted');
    expect(run.takeSteering(), 'accepted');
    store.send(chat, 'late');
    run.settle(chat, success: true);
    expect(chat.msgs.map((m) => m.state), [St.read, St.failed]);
  });

  test('parallel tool metadata follows each invocation across awaits', () async {
    final run = ConversationRun();
    await Future.wait([for (final id in ['a','b'])
      run.withToolRow(Msg(id: id, out:false, text:'', time:1), () async {
        await Future<void>.delayed(Duration.zero);
        expect(run.toolRow?.id, id);
      })]);
    expect(run.toolRow, isNull);
  });

  testWidgets('typed text turns the busy stop button into send/steer',
      (tester) async {
    final ctl = TextEditingController();
    addTearDown(ctl.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var sent = 0;
    var stopped = 0;

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: InputBar(
          ctl: ctl,
          focus: focus,
          busy: true,
          canStop: true,
          reply: null,
          replyName: '',
          onCancelReply: () {},
          onSend: () => sent++,
          onStop: () => stopped++,
          onAttach: () {},
          onEmoji: () {},
          emojiOpen: false,
        ),
      ),
    ));

    expect(
      find.byWidgetPredicate((widget) => widget is TgIcon && widget.ic == Ic.stop),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((widget) => widget is TgIcon && widget.ic == Ic.send),
      findsNothing,
    );

    ctl.text = 'steer this run';
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byWidgetPredicate((widget) => widget is TgIcon && widget.ic == Ic.send),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((widget) => widget is TgIcon && widget.ic == Ic.stop),
      findsNothing,
    );

    await tester.tap(find.byWidgetPredicate(
        (widget) => widget is TgIcon && widget.ic == Ic.send));
    expect(sent, 1);
    expect(stopped, 0);

    ctl.clear();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byWidgetPredicate(
        (widget) => widget is TgIcon && widget.ic == Ic.stop));
    expect(stopped, 1);
  });
}

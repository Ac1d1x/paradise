
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/core/theme.dart' show BubbleGrad;
import 'package:paradise/data/conversation/reply_run.dart';
import 'package:paradise/data/conversation/trace_store.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/persona/persona_store.dart';
import 'package:paradise/data/settings/store_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PersonaStore', () {
    test('creates, selects and persists a card without a Store', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = PersonaStore(
        prefs: prefs,
        chats: () => const [],
        nextId: () => 'p1',
        notify: () {},
        backupDirty: () {},
        saveChat: (_) {},
      );
      store.load();
      final card = store.createPersonaCard(name: 'Alice', description: 'kind');
      expect(store.activePersona.id, card.id);
      expect(store.userName, 'Alice');
      expect(prefs.getString('userPersonas'), contains('Alice'));
    });

    test('a chat lock wins over the active card', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = PersonaStore(
        prefs: prefs,
        chats: () => const [],
        nextId: () => 'p1',
        notify: () {},
        backupDirty: () {},
        saveChat: (_) {},
      );
      store.load();
      final first = store.createPersonaCard(name: 'A');
      final second = store.createPersonaCard(name: 'B');
      final chat = Chat(id: 'c', persona: Persona(name: 'x', prompt: '', color: 0))
        ..personaId = first.id;
      expect(store.activePersona.id, second.id);
      expect(store.personaFor(chat).id, first.id);
    });
  });

  test('StoreSettings owns persistence and clamps the gradient index', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = StoreSettings(
      prefs: prefs,
      notify: ({bool dataChanged = true}) {},
    );
    settings.load();
    settings.setTextSize(21);
    settings.setWallpaperBubbleGrad(999);
    expect(prefs.getDouble('textSize'), 21);
    expect(settings.wallpaperBubbleGrad, BubbleGrad.values.length - 1);
    final reloaded = StoreSettings(
      prefs: prefs,
      notify: ({bool dataChanged = true}) {},
    )..load();
    expect(reloaded.textSize, 21);
  });

  test('ask timeout closes and detaches the waiter', () async {
    final traces = TraceStore(append: (c,m) => c.msgs.add(m), nextId: () => 'm', nowMs: () => 1);
    final chat = Chat(id: 'c', persona: Persona(name: 'x', prompt: '', color: 0));
    final card = Msg(id:'m',out:false,text:'',time:1,data:{'ask':true});
    chat.msgs.add(card);
    final run = ConversationRun();
    expect(await traces.waitForPoll(chat, card, run, timeout: Duration.zero), contains('timed out'));
    expect(card.data['closed'], true);
    expect(traces.askPending,isEmpty);
    run.token.cancel();
  });

  test('TraceStore completes a pending ask poll exactly once', () async {
    final traces = TraceStore(append: (c,m) => c.msgs.add(m), nextId: () => 'm1', nowMs: () => 1);
    final chat = Chat(id: 'c', persona: Persona(name: 'x', prompt: '', color: 0));
    final message = Msg(id: 'm1', out: false, text: '', time: 1, data: {
      'ask': true,
      'q': 'pick',
      'opts': ['a', 'b'],
      'votes': [0, 0],
      'mine': <int>[],
    });
    chat.msgs.add(message);
    final run = ConversationRun();
    final answer = traces.waitForPoll(chat, message, run);
    message.data['mine'] = [1];
    message.data['closed'] = true;
    traces.completeAsk(message);
    expect(await answer, contains('b'));
    expect(traces.askPending, isEmpty);
    run.token.cancel();
  });
}

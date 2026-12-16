import 'dart:async';

import 'background.dart';
import 'core/theme.dart';
import 'data/ai_config.dart';
import 'data/human/notifications.dart';
import 'data/store.dart';
import 'data/store_lease.dart';
import 'ui/workspace/terminal/terminal_session_manager.dart';
import 'data/workspace/workspace_bootstrap.dart';
import 'ui/nav.dart'
    show ChatRouteArgs, appNav, askToolPermission, chatRouteName;
import 'ui/workspace/write_review.dart';

Future<(Store, AiConfig)> loadAppState() async {
  final lease = (await StoreLease.acquire(background: false))!;
  try {
    final store = await Store.load();
    store.releaseWriter = lease.release;
    final ai = await AiConfig.load();
    store.attachAi(ai);
    // Keep disk I/O out of Store.load, which widget tests run in fake async.
    await store.skills.rescan();

    void syncAccent() => themeCtl.setAccent(
        store.wallpaperColor, BubbleGrad.values[store.wallpaperBubbleGrad]);
    syncAccent();
    store.addListener(syncAccent);

    await bootStore(store);
    return (store, ai);
  } catch (_) {
    await lease.release();
    rethrow;
  }
}

void openChatById(Store store, String chatId) {
  final chat = store.chats.where((c) => c.id == chatId).firstOrNull;
  if (chat == null) return;
  final nav = appNav.currentState;
  if (nav == null) return;
  if (store.openId == chat.id) return;
  nav.pushNamed<void>(chatRouteName, arguments: ChatRouteArgs(chat));
}

/// Wires the runtime services onto a freshly loaded store.
Future<void> bootStore(Store store) async {
  await Notifier.instance.init(onTap: (chatId) => openChatById(store, chatId));
  store.tools.askHandler = askToolPermission;
  final workspaceStack = await bootstrapWorkspace();
  store.workspaceStack = workspaceStack;
  store.closeTerminals = (chatId) async {
    final manager = TerminalSessionManager.shared;
    if (chatId == null) return manager.closeAll();
    for (final session in manager.sessions.where((s) => s.chatId == chatId)) {
      await manager.close(session.id);
    }
  };
  store.wsReviewHandler = (write, chat) => askWorkspaceWrite(
        appNav.currentState?.overlay?.context,
        write,
        allowAll: () {
          chat.ws.allowAll = true;
          store.saveChat(chat);
        },
      );
  store.startHuman();
  unawaited(store.runDailyConsolidation());
  unawaited(registerBackground());
}

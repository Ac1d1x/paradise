import 'dart:async';

import 'background.dart';
import 'core/theme.dart';
import 'data/ai_config.dart';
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
    final ai = await AiConfig.load(useDiskCatalog: true);
    store.attachAi(ai, deferRecall: true);
    void syncAccent() => themeCtl.setAccent(
        store.wallpaperColor, BubbleGrad.values[store.wallpaperBubbleGrad]);
    syncAccent();
    store.addListener(syncAccent);

    return (store, ai);
  } catch (_) {
    await lease.release();
    rethrow;
  }
}

String? _pendingNotificationChatId;
bool _notificationNavigationReady = true;

void setNotificationNavigationReady(bool ready) {
  _notificationNavigationReady = ready;
}

void openChatById(Store store, String chatId) {
  final chat = store.chats.where((c) => c.id == chatId).firstOrNull;
  if (chat == null) return;
  final nav = appNav.currentState;
  if (nav == null || !_notificationNavigationReady) {
    _pendingNotificationChatId = chatId;
    return;
  }
  _pendingNotificationChatId = null;
  if (store.openId == chat.id) return;
  nav.pushNamed<void>(chatRouteName, arguments: ChatRouteArgs(chat));
}

/// Wires the runtime services onto a freshly loaded store.
void openPendingNotification(Store store) {
  _notificationNavigationReady = true;
  final chatId = _pendingNotificationChatId;
  _pendingNotificationChatId = null;
  if (chatId != null) openChatById(store, chatId);
}

Future<void> bootStore(Store store, bool Function() closing,
    {Future<void>? notificationReady}) async {
  store.tools.askHandler = askToolPermission;
  await Future.wait<void>([
    if (notificationReady != null) notificationReady,
    store.skills.rescan().catchError((Object _) {
      store.skills.loadReliable = false;
    }),
    bootstrapWorkspace().then<void>((stack) {
      store.workspaceStack = stack;
    }).catchError((Object _) {
      // A missing runtime leaves workspace tools unavailable.
    }),
  ]);
  if (closing()) return;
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
  store.recallCoordinator.configurationChanged();
  store.startHuman();
  unawaited(store.runDailyConsolidation());
  unawaited(registerBackground());
}

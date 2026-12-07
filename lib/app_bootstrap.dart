import 'dart:async';

import 'background.dart';
import 'core/theme.dart';
import 'data/ai_config.dart';
import 'data/human/notifications.dart';
import 'data/store.dart';
import 'data/workspace/workspace_bootstrap.dart';
import 'ui/nav.dart' show appNav, askToolPermission;
import 'ui/workspace/write_review.dart';

Future<(Store, AiConfig)> loadAppState() async {
  final store = await Store.load();
  final ai = await AiConfig.load();
  store.attachAi(ai);
  // Keep disk I/O out of Store.load, which widget tests run in fake async.
  await store.skills.rescan();

  void syncAccent() => themeCtl.setAccent(store.wallpaperColor, BubbleGrad.values[store.wallpaperBubbleGrad]);
  syncAccent();
  store.addListener(syncAccent);

  await bootStore(store);
  return (store, ai);
}

/// Wires the runtime services onto a freshly loaded store.
Future<void> bootStore(Store store) async {
  await Notifier.instance.init();
  store.human!.askHandler = askToolPermission;
  final workspaceStack = await bootstrapWorkspace();
  store.workspaceStack = workspaceStack;
  watchExtractEvents(workspaceStack.channel);
  store.wsReviewHandler = (write, chat) => askWorkspaceWrite(
        appNav.currentState?.overlay?.context,
        write,
        allowAll: () {
          chat.ws.allowAll = true;
          store.saveChat(chat);
        },
      );
  store.startHuman();
  unawaited(registerBackground());
}

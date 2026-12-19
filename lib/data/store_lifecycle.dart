import 'backup/backup_snapshot.dart';
import 'conversation/chat_controller.dart';
import 'store.dart';
import 'workspace/conversation_workspace.dart';

Future<void> shutdownStore(Store store, ChatController chat,
    BackupCoordinator backup, ConversationWorkspace workspace) async {
  chat.runner.closing = true;
  store.proactive.paused = true;
  try {
    try {
      await Future.wait([
        chat.runner.stopAndDrain(store.chats.map((c) => c.id).toSet()),
        if (store.recallCoordinator.store != null)
          store.recallCoordinator.stopAndDrain(),
        backup.close(),
        store.proactive.drain(),
        Future.sync(() => store.speech.stopChat(store.openId)),
        Future.sync(() => store.closeTerminals?.call(null)),
        workspace.closeAllExecSessions(),
        if (store.aiOrNull case final ai?) ai.closeNetwork(),
      ]);
    } finally {
      chat.traces.flush();
      await Future.wait([
        chat.shutdownForReplace(),
        store.worldBooks.flush(),
        if (store.human case final hub?) hub.flush(),
      ]);
    }
  } finally {
    await store.releaseWriter?.call();
  }
}

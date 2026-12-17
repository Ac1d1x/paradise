import 'dart:async';

import '../ai/compaction_types.dart';
import '../ai/errors.dart' show AiCancel;
import '../ai_config.dart';
import '../conversation/chat_persistence.dart';
import '../human/hub.dart';
import '../models.dart';
import 'memory_gardener.dart';
import 'recall_models.dart';
import 'recall_store.dart';

class RecallCoordinator {
  RecallCoordinator({
    required this.persistence,
    required this.chats,
    required this.ai,
    required this.compaction,
    required this.human,
    required this.humanOn,
    required this.nowMs,
    required this.nextId,
    required this.markBackupDirty,
    required this.bump,
  });

  final ChatPersistence persistence;
  final List<Chat> Function() chats;
  final AiConfig? Function() ai;
  final CompactionSettings Function() compaction;
  final HumanHub? Function() human;
  final bool Function() humanOn;
  final int Function() nowMs;
  final String Function() nextId;
  final void Function() markBackupDirty;
  final void Function() bump;

  RecallStore? get store => persistence.recall;
  late final MemoryGardener gardener = MemoryGardener(
    store: store!, nowMs: nowMs, nextId: nextId, commit: persistence.committed);

  void resume() {
    for (final chat in chats()) {
      if (store?.checkpoint(chat.id) != null) checkpointCommitted(chat);
    }
  }

  void checkpointCommitted(Chat chat) => unawaited(distill(chat));

  Future<bool> distill(Chat chat, {bool manual = false, AiCancel? cancel}) async {
    final config = ai();
    final recall = store;
    if (config == null || recall == null) return false;
    final interaction = chat.human;
    bool enabled() => humanOn() && (human()?.settings.innerMonologueEnabled ?? false);
    final monologueEnabled = enabled();
    return gardener.distill(
      chat: chat,
      ai: config,
      settings: compaction(),
      manual: manual,
      monologueEnabled: monologueEnabled,
      cancel: cancel,
      owns: () => persistence.owns(chat) && identical(chat.human, interaction) &&
          identical(config, ai()) && monologueEnabled == enabled(),
      onCommitted: () {
        markBackupDirty();
        bump();
      },
    );
  }

  Future<void> stopAndDrain() => gardener.stopAndDrain();

  Future<void> saveAtom(RecallAtom atom) => _save(atom.scope, (recall) => recall.saveAtom(atom));
  Future<void> deleteAtom(RecallAtom atom) => _save(atom.scope, (recall) => recall.deleteAtom(atom));
  Future<void> saveProfile(RecallProfile profile) => _save(profile.scope, (recall) => recall.saveProfile(profile));

  Future<void> _save(String scope, Future<void> Function(RecallStore) operation) async {
    final recall = store;
    if (recall == null) throw StateError('Recall storage is unavailable');
    final chat = chats().where((item) => item.id == scope).firstOrNull;
    await persistence.committed(() {
      if (scope != globalRecallScope && (chat == null || !persistence.owns(chat))) {
        throw const RecallConflict();
      }
      return operation(recall);
    });
    markBackupDirty();
    bump();
  }
}

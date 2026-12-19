import 'dart:typed_data';

import 'backup.dart';

import '../ai_config.dart';
import '../human/hub.dart';
import '../models.dart';
import '../skills/skill_store.dart';
import '../speech_config.dart';
import '../world_book/world_store.dart';

/// The application state a backup may read or restore.
///
/// This port is deliberately owned by the backup module: it lets export and
/// restore code work against an explicit contract instead of reaching into a
/// `Store` through a `part` file. The composition root implements the port and
/// remains free to change its private layout.
abstract class BackupHost {
  Iterable<String> get chatIds;
  Future<({List<Map<String, dynamic>> chats, Map<String, dynamic>? recall})>
      exportChats();
  List<Map<String, dynamic>> exportPersonas();
  HumanHub? get human;
  AiConfig? get ai;
  SpeechConfig? get speech;
  WorldStore? get worldBooks;
  SkillStore? get skills;
  bool get loadReliable;
  bool get onboarded;

  /// Preferences carried by the curated backup document.
  Map<String, dynamic> exportSettings();

  /// Applies the settings document. In merge mode a preference this device has
  /// already stored keeps its value.
  int applySettings(Map<String, dynamic> settings, {required bool merge});

  Future<void> beginRestore(Set<String> ids);
  void endRestore(Set<String> ids);
  Future<void> replaceChats(List<Chat> chats, Map<String, dynamic>? recall);

  /// Replaces or adds a restored chat and wires its change listener.
  Future<void> upsertRestoredChat(Chat chat, Object? recall);

  Future<void> restoreGlobalRecall(Object recall, {required bool overwrite});

  void migrateLegacyInnerMonologue(bool value);

  /// Persists persona cards after an import.
  void importPersonas(BackupDoc doc, BackupReport report,
      {required bool overwrite});

  bool get streaming;
  void restoreCompleted();

  /// Repaints the UI. [dataChanged] is false for backup bookkeeping, which
  /// must not schedule another backup.
  void bump({bool dataChanged = true});
}

/// A coordinator-owned source of the archive bytes handed to transports.
typedef BackupArchiveExporter = Future<Uint8List> Function();

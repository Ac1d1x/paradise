import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../ai/compaction_types.dart';
import '../db.dart';
import '../models.dart';
import '../recall/recall_store.dart';

/// Loads committed conversations and upgrades the two legacy preference layouts.
Future<({ChatDb? db, bool reliable, Map<String, int> orders})> loadChatStorage(
    SharedPreferences prefs, List<Chat> target,
    {String? dbPath}) async {
  var reliable = true;
  ChatDb? db;
  final orders = <String, int>{};
  try {
    db = await ChatDb.open(path: dbPath);
  } catch (_) {
    db = null;
    reliable = false;
  }

  if (db != null) {
    try {
      target.addAll(await db.loadChats(
          orders: orders, onSkipped: (_) => reliable = false));
      try {
        await db.loadTranscripts(target, onSkipped: (_) => reliable = false);
      } catch (_) {
        // A failed cursor must not hide unrelated transcripts or leave a
        // partially loaded chat with an incorrect next ordinal.
        reliable = false;
        for (final chat in target) {
          try {
            final messages = await db.loadMsgs(chat.id);
            chat.msgs
              ..clear()
              ..addAll(messages);
          } catch (_) {
            chat.msgs.clear();
          }
        }
      }
    } catch (_) {
      await db.close();
      db = null;
      target.clear();
      orders.clear();
      reliable = false;
    }
  }

  if (db == null || (target.isEmpty && reliable)) {
    final raw = prefs.get('chats');
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw as String);
        if (decoded is! List) {
          reliable = false;
        } else {
          for (final j in decoded) {
            if (j is! Map) {
              reliable = false;
              continue;
            }
            try {
              target.add(Chat.fromJson(j.cast<String, dynamic>()));
            } catch (_) {
              reliable = false;
            }
          }
        }
      } catch (_) {
        target.clear();
        reliable = false;
      }
    }
  }

  if (db != null &&
      reliable &&
      prefs.containsKey('chats') &&
      orders.isEmpty &&
      target.isNotEmpty) {
    await db.importLegacy(target);
    await prefs.remove('chats');
  }
  if (db != null) {
    await db.recall.load();
    if (reliable && db.recall.loadReliable) {
      try {
        await _importLegacyCheckpoints(db.recall, target, prefs);
      } catch (_) {
        reliable = false;
      }
    }
  }
  for (var i = 0; i < target.length; i++) {
    orders.putIfAbsent(target[i].id, () => i);
  }
  return (
    db: db,
    reliable: reliable && (db?.recall.loadReliable ?? false),
    orders: orders
  );
}

Future<void> _importLegacyCheckpoints(
    RecallStore store, List<Chat> chats, SharedPreferences prefs) async {
  const prefix = 'ai.compaction.';
  final byId = {for (final chat in chats) chat.id: chat};
  for (final key in prefs.getKeys().where((key) => key.startsWith(prefix))) {
    final id = key.substring(prefix.length);
    final chat = byId[id];
    if (chat != null && store.checkpoint(id) == null) {
      Compaction? value;
      try {
        value = RecallStore.readCheckpoint(prefs.get(key), chat);
      } catch (_) {
        // A malformed legacy entry cannot define a cut in this transcript.
      }
      if (value != null &&
          !await store.commitCheckpoint(id, null, value, valid: () => true)) {
        throw StateError('Checkpoint migration failed');
      }
    }
    if (!await prefs.remove(key)) throw StateError('Checkpoint cleanup failed');
  }
}

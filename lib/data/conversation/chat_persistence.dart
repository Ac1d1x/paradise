import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/perf.dart';
import '../ai/compaction_types.dart';
import '../db.dart';
import '../recall/recall_models.dart';
import '../recall/recall_store.dart';
import '../recall/recall_vector_store.dart';
import '../models.dart';
import 'chat_host.dart';
import 'chat_statistics.dart';
import 'chat_storage_load.dart';

/// SQLite persistence, dirty tracking, and debounced serialized writes for the
/// chat list.
class ChatPersistence {
  ChatPersistence({
    required this.prefs,
    required this.host,
    required List<Chat> Function() chats,
  }) : _chats = chats;

  final SharedPreferences prefs;
  final ChatRuntimeHost host;
  final List<Chat> Function() _chats;

  final StreamBus streams = StreamBus();

  ChatDb? _db;
  RecallStore? get recall => _db?.recall;
  RecallVectorStore? get recallVectors => _db?.recallVectors;
  final _resetHistory = <String, Object>{};
  bool owns(Chat chat) =>
      _chatListeners.containsKey(chat) && _chats().contains(chat);

  /// Recall commits share the same serial tail as chat writes. A failed flush
  /// prevents the dependent operation from observing an older transcript.
  Future<T> committed<T>(Future<T> Function() operation) async {
    await flush();
    final job = _writes.then((_) => operation());
    _writes = job.then<void>((_) {}, onError: (Object _) {});
    return job;
  }

  Future<bool> commitCheckpoint(
      Chat chat, Compaction? expected, Compaction? next,
      {required bool Function() valid}) async {
    try {
      return await committed(() async {
        final store = recall;
        if (store == null) return false;
        final result = await store.commitCheckpoint(chat.id, expected, next,
            valid: () =>
                owns(chat) && !_resetHistory.containsKey(chat.id) && valid());
        if (result) {
          host.backupDirty();
          host.bump();
          if (next != null) host.checkpointCommitted(chat);
        }
        return result;
      });
    } on RecallConflict {
      return false;
    }
  }

  Compaction? checkpoint(String chatId) =>
      _resetHistory.containsKey(chatId) || !_chats().any((c) => c.id == chatId)
          ? null
          : recall?.checkpoint(chatId);

  void resetHistory(Chat chat) {
    _resetHistory[chat.id] = Object();
    replaceMessages(chat, const []);
  }

  Future<({List<Map<String, dynamic>> chats, Map<String, dynamic>? recall})>
      exportBackup() async {
    final db = _db;
    if (db == null) {
      return (chats: [for (final c in _chats()) c.toJson()], recall: null);
    }
    return committed(() async {
      void corrupt(Object error) => throw error;
      final chats = await db.loadChats(onSkipped: corrupt);
      for (final chat in chats) {
        chat.msgs.addAll(await db.loadMsgs(chat.id, onSkipped: corrupt));
      }
      return (
        chats: [for (final c in chats) c.toJson()],
        recall: {
          globalRecallScope: db.recall.exportScope(globalRecallScope),
          for (final c in chats) c.id: db.recall.exportScope(c.id),
        }
      );
    });
  }

  Future<void> restoreChat(Chat chat, Object? data, void Function() install) =>
      committed(() async {
        final db = _db;
        if (db != null) {
          final scope = db.recall.readScope(chat.id, data, chat: chat);
          final ord = _chatOrd[chat.id] ?? maxOrd + 1;
          await db.saveChat(chat, ord, msgs: chat.msgs, restore: scope);
          _chatOrd[chat.id] = ord;
          _resetHistory.remove(chat.id);
        }
        install();
        if (db == null) markDirty(chat, fullRewrite: true);
        host.bump();
      });

  final Set<String> _dirtyIds = {};
  final Map<String, Set<int>> _dirtyMsgs = {};
  final Set<String> _dirtyIdsFallback = {};
  final Map<Chat, VoidCallback> _chatListeners = {};
  final Map<Chat, int> _hooked = {};
  final Map<String, int> _chatOrd = {};

  bool _loadReliable = true;
  bool get loadReliable => _loadReliable;

  int get maxOrd => _chatOrd.values.fold(-1, (a, b) => a > b ? a : b);

  static const _flushMinInterval = Duration(milliseconds: 250);
  static const _flushIdle = Duration(milliseconds: 400);

  DateTime? _lastSaveAt;
  Timer? _saveTimer;
  Future<void> _writes = Future<void>.value();
  final Set<Future<void>> _pendingWrites = {};

  Future<void> load(List<Chat> target, {String? dbPath}) async {
    final loaded = await loadChatStorage(prefs, target, dbPath: dbPath);
    _db = loaded.db;
    _chatOrd.addAll(loaded.orders);
    _loadReliable = loaded.reliable;
    for (final c in target) {
      attach(c);
    }
  }

  final statistics = ChatStatistics();

  void attach(Chat c) {
    if (_chatListeners.containsKey(c)) return;
    void listener() => _onChat(c);
    _chatListeners[c] = listener;
    c.addListener(listener);
    reindex(c);
  }

  void detach(Chat c) {
    statistics.invalidate(c);
    final fn = _chatListeners.remove(c);
    if (fn != null) c.removeListener(fn);
    for (final m in c.msgs) {
      m.onChange = null;
    }
    _dirtyMsgs.remove(c.id);
    _dirtyIdsFallback.remove(c.id);
    _hooked.remove(c);
  }

  void watch(Msg m, Chat c, int i) {
    m.onChange = (_) => _onMsg(c, m, i);
  }

  void reindex(Chat c) {
    statistics.invalidate(c);
    for (var i = 0; i < c.msgs.length; i++) {
      watch(c.msgs[i], c, i);
    }
    _hooked[c] = c.msgs.length;
  }

  /// Appends [m] to [c] and marks only the new row dirty (O(1) instead of
  /// reindexing and rewriting the entire conversation).
  void appendMsg(Chat c, Msg m) {
    statistics.invalidate(c);
    final idx = c.msgs.length;
    c.msgs.add(m);
    watch(m, c, idx);
    _hooked[c] = c.msgs.length;
    _dirtyIds.add(c.id);
    (_dirtyMsgs[c.id] ??= <int>{}).add(idx);
  }

  /// Dense indices change on removal or insertion. Detach stale callbacks
  /// before replacing the transcript so late tool completions stay isolated.
  void replaceMessages(Chat c, Iterable<Msg> messages) {
    final next = messages.toList();
    for (final m in c.msgs) {
      m.onChange = null;
    }
    c.msgs
      ..clear()
      ..addAll(next);
    reindex(c);
    markDirty(c, fullRewrite: true);
  }

  void markDirty(Chat c, {bool fullRewrite = false}) {
    _dirtyIds.add(c.id);
    if (fullRewrite) _dirtyIdsFallback.add(c.id);
  }

  void markDeleted(String chatId) {
    _dirtyIds.add(chatId);
  }

  void markAllDirty() {
    final list = _chats();
    _dirtyIds.addAll(list.map((e) => e.id));
    _dirtyIdsFallback.addAll(list.map((e) => e.id));
    host.bump();
    scheduleSave();
  }

  void _onChat(Chat c) {
    _dirtyIds.add(c.id);
    if ((_hooked[c] ?? -1) != c.msgs.length) {
      _dirtyIdsFallback.add(c.id);
      reindex(c);
    }
    host.bump();
    scheduleSave();
  }

  void _onMsg(Chat c, Msg m, int i) {
    statistics.invalidate(c);
    _dirtyIds.add(c.id);
    if (i < 0 || i >= c.msgs.length || !identical(c.msgs[i], m)) {
      _dirtyIdsFallback.add(c.id);
    } else {
      (_dirtyMsgs[c.id] ??= <int>{}).add(i);
      streams.bump(m.id);
    }
    scheduleSave();
  }

  void scheduleSave() {
    host.backupDirty();
    if (_saveTimer?.isActive ?? false) return;
    final last = _lastSaveAt;
    var wait = _flushIdle;
    if (last != null) {
      final since = DateTime.now().difference(last);
      if (since < _flushMinInterval) wait = _flushMinInterval - since;
    }
    _saveTimer = Timer(wait, () {
      saveNow();
    });
  }

  /// Immediately commits any debounced chat/message writes to SQLite.
  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    do {
      _saveNow();
      await Future.wait(_pendingWrites.toList());
      await _writes;
    } while (_pendingWrites.isNotEmpty || _dirtyIds.isNotEmpty);
  }

  void saveNow() => _saveNow();

  void _saveNow() {
    if (_dirtyIds.isEmpty) return;
    _lastSaveAt = DateTime.now();
    final ids = [..._dirtyIds];
    final dirty = Map.of(_dirtyMsgs);
    final fallback = Set.of(_dirtyIdsFallback);
    _dirtyIds.clear();
    _dirtyMsgs.clear();
    _dirtyIdsFallback.clear();
    final job = _writes.then((_) => _writeBatch(ids, dirty, fallback));
    _pendingWrites.add(job);
    // Flush observes the original futures, the serial tail always recovers.
    _writes = job.then<void>((_) {
      _pendingWrites.remove(job);
    }, onError: (Object error) {
      _pendingWrites.remove(job);
      _restoreBatch(ids, dirty, fallback);
      scheduleSave();
    });
  }

  Future<void> _writeBatch(List<String> ids, Map<String, Set<int>> dirty,
      Set<String> fallback) async {
    final list = _chats();
    final db = _db;
    if (db == null) {
      for (final id in ids) {
        _resetHistory.remove(id);
      }
      final saved = await prefs.setString(
          'chats', jsonEncode(list.map((e) => e.toJson()).toList()));
      if (!saved) throw StateError('Chat write failed');
      return;
    }
    for (final id in ids) {
      final at = list.indexWhere((e) => e.id == id);
      if (at < 0) {
        await db.deleteChat(id);
        _chatOrd.remove(id);
        _resetHistory.remove(id);
      } else {
        final c = list[at];
        _chatOrd[id] ??= maxOrd + 1;
        final rows =
            fallback.contains(id) ? null : (dirty[id] ?? const <int>{});
        final reset = _resetHistory[id];
        await db.saveChat(c, _chatOrd[id]!,
            msgs: c.msgs, dirty: rows, resetHistory: reset != null);
        if (identical(_resetHistory[id], reset)) _resetHistory.remove(id);
      }
    }
  }

  void _restoreBatch(
      List<String> ids, Map<String, Set<int>> dirty, Set<String> fallback) {
    _dirtyIds.addAll(ids);
    for (final entry in dirty.entries) {
      (_dirtyMsgs[entry.key] ??= <int>{}).addAll(entry.value);
    }
    _dirtyIdsFallback.addAll(fallback);
  }

  Future<void> shutdown() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    // Keep the database and listeners alive if the flush fails. The caller can
    // surface the failure and a scheduled retry can still use the same handle.
    await flush();
    for (final c in _chats()) {
      detach(c);
    }
    try {
      await _db?.close();
    } catch (_) {}
    _db = null;
  }
}

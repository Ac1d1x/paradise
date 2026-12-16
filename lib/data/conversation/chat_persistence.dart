import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/perf.dart';
import '../db.dart';
import '../models.dart';
import 'chat_host.dart';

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

  /// Loads chats from SQLite, or falls back to the SharedPreferences `'chats'`
  /// JSON blob when SQLite is unavailable (e.g. non-FFI widget tests).
  Future<void> load(List<Chat> target, {String? dbPath}) async {
    var reliable = true;
    try {
      _db = await ChatDb.open(path: dbPath);
    } catch (_) {
      _db = null;
      reliable = false;
    }

    if (_db != null) {
      try {
        target.addAll(await _db!.loadChats(onSkipped: (_) => reliable = false));
        try {
          _chatOrd.addAll(await _db!.chatOrds());
        } catch (_) {
          reliable = false;
        }
        for (var i = 0; i < target.length; i++) {
          _chatOrd.putIfAbsent(target[i].id, () => i);
        }
        for (final c in target) {
          try {
            c.msgs.addAll(
                await _db!.loadMsgs(c.id, onSkipped: (_) => reliable = false));
          } catch (_) {
            reliable = false;
          }
        }
      } catch (_) {
        _db = null;
        target.clear();
        _chatOrd.clear();
        reliable = false;
      }
    }

    if (_db == null || (target.isEmpty && reliable)) {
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

    if (_db != null &&
        reliable &&
        prefs.containsKey('chats') &&
        _chatOrd.isEmpty &&
        target.isNotEmpty) {
      await _db!.importLegacy(target);
      await prefs.remove('chats');
    }
    _loadReliable = reliable;
    for (var i = 0; i < target.length; i++) {
      _chatOrd.putIfAbsent(target[i].id, () => i);
    }
    for (final c in target) {
      attach(c);
    }
  }

  void attach(Chat c) {
    if (_chatListeners.containsKey(c)) return;
    void listener() => _onChat(c);
    _chatListeners[c] = listener;
    c.addListener(listener);
    reindex(c);
  }

  void detach(Chat c) {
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
    for (var i = 0; i < c.msgs.length; i++) {
      watch(c.msgs[i], c, i);
    }
    _hooked[c] = c.msgs.length;
  }

  /// Appends [m] to [c] and marks only the new row dirty (O(1) instead of
  /// reindexing and rewriting the entire conversation).
  void appendMsg(Chat c, Msg m) {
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
    await _saveNow();
    await _writes;
  }

  /// Starts a save without making ordinary UI mutations await disk I/O.
  /// [flush] is the explicit awaited boundary for lifecycle code.
  void saveNow() {
    unawaited(_saveNow().then<void>((_) {}, onError: (_, __) {}));
  }

  Future<void> _saveNow() async {
    _lastSaveAt = DateTime.now();
    final db = _db;
    if (db == null) {
      if (_dirtyIds.isEmpty) return;
      final ids = [..._dirtyIds];
      final dirty = Map<String, Set<int>>.fromEntries(
        _dirtyMsgs.entries.map((e) => MapEntry(e.key, Set<int>.of(e.value))),
      );
      final fallback = Set<String>.of(_dirtyIdsFallback);
      _dirtyIds.clear();
      _dirtyMsgs.clear();
      _dirtyIdsFallback.clear();
      try {
        await prefs.setString(
            'chats', jsonEncode(_chats().map((e) => e.toJson()).toList()));
      } catch (_) {
        _restoreBatch(ids, dirty, fallback);
        scheduleSave();
        rethrow;
      }
      return;
    }
    if (_dirtyIds.isEmpty) return;
    final ids = [..._dirtyIds];
    final dirty = Map<String, Set<int>>.fromEntries(
      _dirtyMsgs.entries.map((e) => MapEntry(e.key, Set<int>.of(e.value))),
    );
    final fallback = Set<String>.of(_dirtyIdsFallback);
    _dirtyIds.clear();
    _dirtyMsgs.clear();
    _dirtyIdsFallback.clear();
    await _enqueueSave(db, ids, dirty, fallback);
  }

  Future<void> _enqueueSave(ChatDb db, List<String> ids,
      Map<String, Set<int>> dirty, Set<String> fallback) {
    final job =
        _writes.then<void>((_) => _writeBatch(db, ids, dirty, fallback));
    // A failed background write must not poison the serial queue. The returned
    // job still carries the error to flush(), while later retries can run.
    _writes = job.then<void>((_) {}, onError: (_, __) {});
    return job;
  }

  Future<void> _writeBatch(ChatDb db, List<String> ids,
      Map<String, Set<int>> dirty, Set<String> fallback) async {
    final list = _chats();
    try {
      for (final id in ids) {
        final at = list.indexWhere((e) => e.id == id);
        if (at < 0) {
          _chatOrd.remove(id);
          await db.deleteChat(id);
        } else {
          final c = list[at];
          _chatOrd[id] ??= maxOrd + 1;
          final rows =
              fallback.contains(id) ? null : (dirty[id] ?? const <int>{});
          await db.saveChat(c, _chatOrd[id]!, msgs: c.msgs, dirty: rows);
        }
      }
    } catch (_) {
      _restoreBatch(ids, dirty, fallback);
      scheduleSave();
      rethrow;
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

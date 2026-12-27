import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'models.dart';
import 'recall/recall_fts.dart';
import 'recall/recall_store.dart';
import 'recall/recall_models.dart' show globalRecallScope;
import 'recall/recall_vector_store.dart';

/// Message history on SQLite.
///
/// This used to be one SharedPreferences key holding the whole chat list as a
/// single json blob. Two things were wrong with that at scale, and both were
/// measured rather than guessed: every message rewrote the entire blob, so
/// encoding alone cost 478ms at 47 MiB and extrapolates to about ten seconds at
/// a gigabyte, and the blob was parsed in a try/catch that cleared every chat,
/// so one record that failed to parse threw away the lot.
///
/// Messages use dense zero-based indices. Existing REAL columns accept them too.
class ChatDb {
  ChatDb._(this._db);

  final Database _db;
  late final recall =
      RecallStore(_db, onAtomsChanged: recallVectors.invalidate);
  late final recallVectors = RecallVectorStore(_db);

  static const _file = 'paradise.db';
  static const _version = 4;

  /// Pages SQLite keeps in the write-ahead log before it checkpoints back into
  /// the database file. Kelivo pins the same 1000-page cadence explicitly
  /// (`AppDatabase.walAutoCheckpointPages`) rather than trusting the default,
  /// so the cost of a checkpoint is a known quantity rather than a surprise
  /// during a streaming flush.
  static const _walAutoCheckpointPages = 1000;

  /// Ceiling on retained journal/WAL storage after a checkpoint. Kelivo's
  /// `journalSizeLimitBytes` is 16 MiB and this matches it: it is not a promise
  /// that a live WAL never exceeds the value, only that a checkpointed one does
  /// not keep the space.
  static const _journalSizeLimitBytes = 16 << 20;

  static const _busyTimeoutMillis = 5000;

  static Future<ChatDb> open({String? path}) async {
    final db = await openDatabase(
      path ?? _file,
      version: _version,
      onConfigure: (db) async {
        // Every pragma below is best effort, and they do not all go through the
        // same call. Both halves of that are load bearing.
        //
        // journal_mode answers with a row (the mode it settled on), and
        // Android's SQLiteDatabase.execSQL refuses any statement that returns
        // rows: `execute` throws "Queries can be performed using SQLiteDatabase
        // query or rawQuery methods only", onConfigure propagates it, and
        // openDatabase closes the connection. That took the whole database down
        // with it, and because the chat blob is deleted once it has been
        // migrated there was no fallback left, so the app came up with no
        // history at all — the data was on disk the whole time, unread.
        // rawQuery is the call that accepts a result set.
        //
        // Wrapped, all of them, because a device whose SQLite rejects a knob
        // must not lose the history over it. foreign_keys is the one that
        // costs something when it does not take (messages outlive their chat),
        // so it goes first and on its own; everything after it is tuning.
        //
        // onConfigure, not onCreate: foreign_keys is a no-op inside a
        // transaction and onCreate runs in one, so setting it there turns the
        // cascade off without saying so.
        try {
          await db.execute('PRAGMA foreign_keys = ON');
        } catch (_) {}
        // WAL is ported from kelivo's AppDatabase setup. The default rollback
        // journal fsyncs the journal and the database on every committing
        // transaction, and the store commits one chat per streaming flush, so
        // the default put a synchronous disk barrier in the path of every
        // checkpoint. Under WAL, `synchronous = NORMAL` still guarantees crash
        // consistency — a power loss can only drop transactions since the last
        // checkpoint, and the chat is rewritten in full by the next flush — so
        // it removes the per-write fsync without trading away the record.
        try {
          await db.rawQuery('PRAGMA journal_mode = WAL');
        } catch (_) {}
        for (final p in const [
          'PRAGMA synchronous = NORMAL',
          'PRAGMA busy_timeout = $_busyTimeoutMillis',
          'PRAGMA wal_autocheckpoint = $_walAutoCheckpointPages',
          'PRAGMA journal_size_limit = $_journalSizeLimitBytes',
          // A 64 MiB page cache for the connection. The history is read whole
          // per chat, so a warmer cache turns a re-entered conversation into a
          // memory read instead of a set of page faults against the file.
          'PRAGMA cache_size = -65536',
        ]) {
          try {
            await db.execute(p);
          } catch (_) {}
        }
      },
      onUpgrade: (db, from, _) async {
        if (from < 2) await RecallStore.create(db);
        if (from < 3) await RecallVectorStore.create(db);
        // v4: topic_id column, topic table, and the FTS5 index backfilled
        // with every card the v3 library already owned.
        if (from < 4) await _upgradeToV4(db);
      },
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE chats (
            id    TEXT PRIMARY KEY,
            ord   INTEGER NOT NULL,
            head  TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE messages (
            chat_id TEXT    NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
            ord     INTEGER    NOT NULL,
            data    TEXT    NOT NULL,
            PRIMARY KEY (chat_id, ord)
          )
        ''');
        await RecallStore.create(db);
        await RecallVectorStore.create(db);
      },
    );
    return ChatDb._(db);
  }

  /// v4 migration. Every step is idempotent so an interrupted upgrade can
  /// resume on the next open, and the FTS index is rebuilt from the
  /// committed rows instead of trusting any partial prior state.
  static Future<void> _upgradeToV4(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(recall_atoms)');
    if (columns.isNotEmpty && !columns.any((c) => c['name'] == 'topic_id')) {
      await db.execute('ALTER TABLE recall_atoms ADD COLUMN topic_id TEXT');
    }
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_recall_atoms_scope_topic '
        'ON recall_atoms(scope, topic_id)');
    await db.execute('''CREATE TABLE IF NOT EXISTS recall_topics (
      id TEXT PRIMARY KEY,
      scope TEXT NOT NULL,
      name TEXT NOT NULL,
      summary TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL,
      version INTEGER NOT NULL DEFAULT 1
    )''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_recall_topics_scope ON recall_topics(scope)');
    await RecallFts.create(db);
    await RecallFts.rebuild(db);
  }

  Future<void> close() => _db.close();

  /// Reads a SQLite pragma back.
  ///
  /// Exposed so a test can prove the connection contract actually took effect.
  /// The pragmas are set in `onConfigure`, and a refactor that moved them
  /// somewhere a transaction cannot observe would otherwise revert to the
  /// default two-fsync commit with nothing failing. Kelivo reads its contract
  /// back the same way (`ChatDatabaseRepository` asserts journal_mode and
  /// synchronous after opening).
  Future<Object?> pragma(String name) async {
    final rows = await _db.rawQuery('PRAGMA $name');
    return rows.isEmpty ? null : rows.first.values.first;
  }

  // ---- chats -------------------------------------------------------------

  /// Loads every chat's metadata with its messages still unread.
  ///
  /// Ordering is by [ord], which is what the list was before, so the sidebar
  /// does not reshuffle itself the first time after the migration. A head that
  /// fails to parse is skipped rather than fatal: one bad row costs one chat,
  /// not the history, which is the failure that killed the blob loader.
  /// [onSkipped] reports each skipped row so the caller can tell a complete
  /// read from one that lost something and keep its backup guard closed.
  Future<List<Chat>> loadChats(
      {void Function(Object error)? onSkipped,
      Map<String, int>? orders}) async {
    final rows = await _db.query('chats', orderBy: 'ord ASC');
    final out = <Chat>[];
    for (final r in rows) {
      try {
        final head = jsonDecode(r['head']! as String) as Map<String, dynamic>;
        final chat = Chat.fromJson({...head, 'msgs': <dynamic>[]});
        orders?[chat.id] = (r['ord'] as num).toInt();
        out.add(chat);
      } catch (e) {
        onSkipped?.call(e);
      }
    }
    return out;
  }

  /// Walk the existing composite key in bounded batches, including legacy
  /// REAL ordinals. Only decoded messages stay resident between batches.
  Future<void> loadTranscripts(List<Chat> chats,
      {required void Function(Object) onSkipped}) async {
    if (chats.isEmpty) return;
    const limit = 512;
    final targets = {for (final chat in chats) chat.id: chat};
    String? lastId;
    num? lastOrd;
    while (true) {
      // Two disjoint index ranges also work on Android SQLite versions
      // predating row-value comparisons (SQLite 3.15).
      const select = 'SELECT chat_id, ord, data FROM messages';
      const order = 'ORDER BY chat_id, ord LIMIT ?';
      final rows = lastId == null
          ? await _db.rawQuery('$select $order', [limit])
          : await _db.rawQuery(
              '$select WHERE chat_id = ? AND ord > ? '
              'UNION ALL $select WHERE chat_id > ? $order',
              [lastId, lastOrd, lastId, limit]);
      for (final row in rows) {
        final chat = targets[row['chat_id']];
        if (chat == null) continue;
        try {
          chat.msgs.add(Msg.fromJson(
              jsonDecode(row['data'] as String) as Map<String, dynamic>));
        } catch (error) {
          onSkipped(error);
        }
      }
      if (rows.length < limit) break;
      lastId = rows.last['chat_id'] as String;
      lastOrd = rows.last['ord'] as num;
    }
  }

  /// Loads every message of a chat, oldest first. The store holds a chat's
  /// whole history in memory, so this is the load path rather than a paging
  /// one; a row that does not parse is skipped, not fatal. [onSkipped] is the
  /// same completeness signal [loadChats] exposes.
  Future<List<Msg>> loadMsgs(String chatId,
      {void Function(Object error)? onSkipped}) async {
    final rows = await _db.query('messages',
        columns: ['data'],
        where: 'chat_id = ?',
        whereArgs: [chatId],
        orderBy: 'ord ASC');
    final out = <Msg>[];
    for (final r in rows) {
      try {
        out.add(Msg.fromJson(
            jsonDecode(r['data']! as String) as Map<String, dynamic>));
      } catch (e) {
        onSkipped?.call(e);
      }
    }
    return out;
  }

  /// Migrate the pre-SQLite blob atomically, before discarding its source.
  Future<void> importLegacy(List<Chat> chats) async {
    final batch = _db.batch();
    for (final (index, chat) in chats.indexed) {
      batch.insert('chats', {
        'id': chat.id,
        'ord': index,
        'head': jsonEncode(chat.toJson(includeMessages: false)),
      });
      for (final (ordinal, msg) in chat.msgs.indexed) {
        batch.insert('messages', {
          'chat_id': chat.id,
          'ord': ordinal,
          'data': jsonEncode(msg.toJson()),
        });
      }
    }
    await batch.commit(noResult: true);
  }

  /// Writes a chat's metadata, leaving its messages alone.
  ///
  /// With [msgs] set, the whole message list is rewritten in the same
  /// transaction, which is how the store persists a chat: one chat per flush,
  /// never the whole list, and never a half saved chat.
  ///
  /// [dirty] is the incremental path and is what a streaming flush uses. The
  /// full rewrite above is O(history) per save: deleting and re-inserting every
  /// row of a 2000 message chat costs 2000 encodes and 2000 row writes, and the
  /// store flushes once per streamed chunk. With [dirty] only the ordinals whose
  /// messages actually changed are written, so a chunk that grew one bubble
  /// costs one encode and one row. This mirrors kelivo's
  /// `_replaceMessageParts`, which rewrites the parts of the one revision that
  /// changed rather than the conversation. A null [dirty] keeps the old
  /// whole-list behaviour, which is still the right answer for a restore, a
  /// migration or a reorder, where every row is genuinely new.
  Future<void> saveChat(Chat c, int ord,
      {List<Msg>? msgs,
      Set<int>? dirty,
      bool headDirty = true,
      bool resetHistory = false,
      RecallScope? restore}) async {
    await _db.transaction((txn) => _writeChat(txn, c, ord,
        msgs: msgs,
        dirty: dirty,
        headDirty: headDirty,
        resetHistory: resetHistory,
        restore: restore));
    if (restore != null) {
      recall.publishScope(c.id, restore);
    } else if (resetHistory) {
      recall.historyCleared(c.id);
    }
  }

  Future<void> restoreChats(
      Map<Chat, int> chats, Map<String, dynamic>? data) async {
    final scopes = {
      for (final c in chats.keys)
        c.id: recall.readScope(c.id, data?[c.id], chat: c),
      if (data?[globalRecallScope] case final global?)
        globalRecallScope: recall.readScope(globalRecallScope, global),
    };
    await _db.transaction((txn) async {
      for (final item in chats.entries) {
        final c = item.key;
        await _writeChat(txn, c, item.value,
            msgs: c.msgs, restore: scopes[c.id]);
      }
      if (scopes[globalRecallScope] case final global?) {
        await RecallStore.writeScope(txn, globalRecallScope, global);
      }
    });
    scopes.forEach(recall.publishScope);
  }

  Future<void> _writeChat(Transaction txn, Chat c, int ord,
      {List<Msg>? msgs,
      Set<int>? dirty,
      bool headDirty = true,
      bool resetHistory = false,
      RecallScope? restore}) async {
    final head = headDirty ? c.toJson(includeMessages: false) : null;
    // UPSERT, not INSERT OR REPLACE. `replace` resolves an id conflict by
    // deleting the old chats row first, and messages.chat_id carries ON
    // DELETE CASCADE, so every message of the chat is wiped before the new
    // head lands. The full rewrite path hid this by re-inserting all rows
    // inside the same transaction; the incremental and head-only paths write
    // only their own rows and lost the rest. `ON CONFLICT DO UPDATE` keeps
    // the parent row alive, which keeps the children alive.
    if (head != null) {
      await txn.rawInsert(
        'INSERT INTO chats (id, ord, head) VALUES (?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET ord = excluded.ord, head = excluded.head',
        [c.id, ord, jsonEncode(head)],
      );
    }
    if (restore != null) {
      await RecallStore.writeScope(txn, c.id, restore);
    } else if (resetHistory) {
      await RecallStore.clearHistory(txn, c.id);
    }
    if (msgs == null) return;
    // An explicitly empty set means "the head changed, the messages did not"
    // (a draft keystroke, a mute toggle). There is nothing to write, and
    // skipping the delete-and-reinsert is the whole point of tracking rows at
    // all: the old code rewrote every message of the chat for a keystroke.
    if (dirty != null && dirty.isEmpty) return;
    if (dirty != null) {
      final batch = txn.batch();
      // The full rewrite below keys rows by dense index (0..n-1), so the
      // incremental path has to use the same ordinal or the two would
      // disagree about which row a message lives in.
      for (final i in dirty) {
        if (i < 0 || i >= msgs.length) continue;
        batch.insert(
          'messages',
          {'chat_id': c.id, 'ord': i, 'data': jsonEncode(msgs[i].toJson())},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
      return;
    }
    await txn.delete('messages', where: 'chat_id = ?', whereArgs: [c.id]);
    final batch = txn.batch();
    for (var i = 0; i < msgs.length; i++) {
      batch.insert(
        'messages',
        {'chat_id': c.id, 'ord': i, 'data': jsonEncode(msgs[i].toJson())},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> deleteChat(String id) async {
    await _db.transaction((txn) async {
      await RecallStore.deleteScope(txn, id);
      await txn.delete('chats', where: 'id = ?', whereArgs: [id]);
    });
    recall.scopeDeleted(id);
  }

  // ---- messages ----------------------------------------------------------

  Future<int> count(String chatId) async {
    final r = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM messages WHERE chat_id = ?', [chatId]);
    return Sqflite.firstIntValue(r) ?? 0;
  }
}

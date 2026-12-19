import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../ai/compaction_types.dart';
import '../models.dart';
import 'recall_models.dart';
import 'recall_settings.dart';

/// SQLite owns the committed recall state. The in-memory view is published
/// only after a transaction succeeds, while ChatPersistence serializes writes.
class RecallStore {
  RecallStore(this._db, {this.onAtomsChanged});
  final void Function()? onAtomsChanged;
  final Database _db;
  RecallSettings Function() readSettings = () => const RecallSettings();
  RecallSettings get settings => readSettings();
  int atomRevision = 0;
  void _atomsChanged() {
    atomRevision++;
    onAtomsChanged?.call();
  }
  int get atomCount => _atoms.length;
  List<RecallAtom> get allAtoms => List.unmodifiable(_atoms.values);
  int remaining(String scope) {
    final limit = settings.atomCap(scope);
    return (limit - atoms(scope).length).clamp(0, limit);
  }

  final _checkpoints = <String, Compaction>{};
  final _profiles = <String, RecallProfile>{};
  final _atoms = <String, RecallAtom>{};
  bool loadReliable = true;

  RecallAtom? atom(String id) => _atoms[id];
  Compaction? checkpoint(String chatId) => _checkpoints[chatId];
  RecallProfile profile(String scope) =>
      _profiles[scope] ?? RecallProfile(scope);
  List<RecallAtom> atoms(String scope) =>
      _atoms.values.where((a) => a.scope == scope).toList();

  static Future<void> create(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE chat_checkpoints (
      chat_id TEXT PRIMARY KEY REFERENCES chats(id) ON DELETE CASCADE,
      data TEXT NOT NULL
    )''');
    await db.execute('''CREATE TABLE recall_atoms (
      id TEXT PRIMARY KEY, scope TEXT NOT NULL, kind TEXT NOT NULL,
      text TEXT NOT NULL, triggers TEXT NOT NULL, locked INTEGER NOT NULL DEFAULT 0,
      always_on INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
    )''');
    await db.execute('CREATE INDEX recall_atoms_scope ON recall_atoms(scope)');
    await db.execute('''CREATE TABLE recall_profiles (
      scope TEXT PRIMARY KEY, core TEXT NOT NULL DEFAULT '',
      monologue TEXT NOT NULL DEFAULT '', distilled_through TEXT NOT NULL DEFAULT '',
      distilled_at INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 1
    )''');
  }

  Future<void> load() async {
    await _loadRows('chat_checkpoints', (row) {
      final value = Compaction.fromJson(_object(row['data']));
      if (value.summary.trim().isEmpty || value.upToMessageId.isEmpty) {
        throw const FormatException('Invalid checkpoint');
      }
      _checkpoints[row['chat_id'] as String] = value;
    });
    await _loadRows('recall_atoms', (row) {
      final atom = RecallAtom.fromJson({
        ...row,
        'triggers': jsonDecode(row['triggers'] as String),
        'locked': row['locked'] == 1,
        'alwaysOn': row['always_on'] == 1,
        'createdAt': row['created_at'],
        'updatedAt': row['updated_at'],
      });
      _atomsChanged();
      _atoms[atom.id] = atom;
    });
    await _loadRows('recall_profiles', (row) {
      final profile = RecallProfile.fromJson({
        ...row,
        'distilledThrough': row['distilled_through'],
        'distilledAt': row['distilled_at'],
      });
      _profiles[profile.scope] = profile;
    });
  }

  Future<void> _loadRows(
      String table, void Function(Map<String, Object?>) read) async {
    try {
      for (final row in await _db.query(table)) {
        try {
          read(row);
        } catch (_) {
          loadReliable = false;
        }
      }
    } catch (_) {
      loadReliable = false;
    }
  }

  /// Imports legacy and restored checkpoints only with an exact local anchor.
  static Compaction? readCheckpoint(Object? raw, Chat chat) {
    final candidate = Compaction.fromJson(_object(raw));
    if (candidate.summary.trim().isEmpty || candidate.upToMessageId.isEmpty) {
      return null;
    }
    for (final message in chat.msgs) {
      if (message.id != candidate.upToMessageId || message.service) continue;
      if (candidate.upToTimestamp != 0 &&
          message.time != candidate.upToTimestamp) {
        return null;
      }
      return Compaction(
        summary: candidate.summary,
        upToMessageId: message.id,
        upToTimestamp: message.time,
        createdAt: candidate.createdAt,
        reasoningDigest: candidate.reasoningDigest,
      );
    }
    return null;
  }

  Future<bool> commitCheckpoint(
      String chatId, Compaction? expected, Compaction? next,
      {required bool Function() valid}) async {
    final committed = await _db.transaction((txn) async {
      if (!loadReliable ||
          !valid() ||
          !identical(checkpoint(chatId), expected)) {
        return false;
      }
      final chat = await txn.query('chats',
          columns: ['id'], where: 'id = ?', whereArgs: [chatId]);
      if (chat.isEmpty || !valid()) return false;
      await _writeCheckpoint(txn, chatId, next);
      if (!valid()) throw const RecallConflict();
      return true;
    });
    if (committed) publishCheckpoint(chatId, next);
    return committed;
  }

  Future<void> saveAtom(RecallAtom atom) async {
    RecallAtom.fromJson(atom.toJson());
    final previous = _atoms[atom.id];
    if (atom.version != (previous?.version ?? 0) + 1 ||
        (previous != null && previous.scope != atom.scope)) {
      throw const RecallConflict();
    }
    await _db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery(
          'SELECT COUNT(*) FROM recall_atoms WHERE scope = ?', [atom.scope]));
      if (!_atoms.containsKey(atom.id) &&
          count! >= settings.atomCap(atom.scope)) {
        throw StateError('Recall scope is full');
      }
      await txn.delete('recall_atoms', where: 'id = ?', whereArgs: [atom.id]);
      await writeAtom(txn, atom);
    });
    _atomsChanged();
    _atoms[atom.id] = atom;
  }

  Future<void> deleteAtom(RecallAtom atom) async {
    final id = atom.id;
    if (!identical(_atoms[id], atom)) throw const RecallConflict();
    await _db.delete('recall_atoms', where: 'id = ?', whereArgs: [id]);
    _atomsChanged();
    _atoms.remove(id);
  }

  Future<void> saveProfile(RecallProfile profile) async {
    RecallProfile.fromJson(profile.toJson());
    final old = _profiles[profile.scope];
    if (old != null && profile.version != old.version + 1) {
      throw const RecallConflict();
    }
    await _db.transaction((txn) => writeProfile(txn, profile));
    _profiles[profile.scope] = profile;
  }

  Future<bool> commitDistillation({
    required String scope,
    required RecallProfile expectedProfile,
    required RecallProfile nextProfile,
    required List<RecallAtom> expectedAtoms,
    required List<RecallAtom> nextAtoms,
    RecallProfile? expectedGlobalProfile,
    RecallProfile? nextGlobalProfile,
    required bool Function() valid,
  }) async {
    final committed = await _db.transaction((txn) async {
      bool matches(RecallProfile expected) {
        final current = _profiles[expected.scope];
        return current == null
            ? expected.version == 1
            : identical(current, expected);
      }

      if (!loadReliable ||
          !valid() ||
          !matches(expectedProfile) ||
          (expectedGlobalProfile != null && !matches(expectedGlobalProfile))) {
        return false;
      }
      final scopes = {
        scope,
        if (expectedGlobalProfile != null) globalRecallScope
      };
      final writable = {for (final atom in expectedAtoms) atom.id: atom};
      for (final expected in expectedAtoms) {
        if (!identical(_atoms[expected.id], expected) ||
            expected.locked ||
            !scopes.contains(expected.scope)) {
          return false;
        }
      }
      for (final atom in nextAtoms) {
        final old = writable[atom.id];
        if (!scopes.contains(atom.scope) ||
            (old == null &&
                (_atoms.containsKey(atom.id) || atom.version != 1)) ||
            (old != null && old.scope != atom.scope)) {
          return false;
        }
      }
      for (final key in scopes) {
        final growth = nextAtoms.where((a) => a.scope == key).length -
            expectedAtoms.where((a) => a.scope == key).length;
        if (growth > remaining(key)) return false;
      }
      for (final atom in expectedAtoms) {
        if (nextAtoms.contains(atom)) continue;
        final removed = await txn.delete('recall_atoms',
            where: 'id = ? AND version = ? AND locked = 0',
            whereArgs: [atom.id, atom.version]);
        if (removed != 1) throw const RecallConflict();
      }
      for (final atom in nextAtoms) {
        if (!expectedAtoms.contains(atom)) await writeAtom(txn, atom);
      }
      await writeProfile(txn, nextProfile);
      if (nextGlobalProfile != null) {
        await writeProfile(txn, nextGlobalProfile);
      }
      if (!valid()) throw const RecallConflict();
      return true;
    });
    if (!committed) return false;
    for (final atom in expectedAtoms) {
      _atomsChanged();
      _atoms.remove(atom.id);
    }
    for (final atom in nextAtoms) {
      _atomsChanged();
      _atoms[atom.id] = atom;
    }
    _profiles[scope] = nextProfile;
    if (nextGlobalProfile != null) {
      _profiles[globalRecallScope] = nextGlobalProfile;
    }
    return true;
  }

  void publishCheckpoint(String chatId, Compaction? value) {
    if (value == null) {
      _checkpoints.remove(chatId);
    } else {
      _checkpoints[chatId] = value;
    }
  }

  static Future<void> _writeCheckpoint(
      DatabaseExecutor txn, String chatId, Compaction? value) async {
    if (value == null) {
      await txn.delete('chat_checkpoints',
          where: 'chat_id = ?', whereArgs: [chatId]);
    } else {
      await txn.insert('chat_checkpoints',
          {'chat_id': chatId, 'data': jsonEncode(value.toJson())},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  static Future<void> clearHistory(DatabaseExecutor txn, String chatId) async {
    await _writeCheckpoint(txn, chatId, null);
    await txn.rawUpdate(
        "UPDATE recall_profiles SET distilled_through = '', distilled_at = 0, "
        'version = version + 1 WHERE scope = ?',
        [chatId]);
  }

  void historyCleared(String chatId) {
    publishCheckpoint(chatId, null);
    final old = _profiles[chatId];
    if (old != null) {
      _profiles[chatId] = RecallProfile(chatId,
          core: old.core, monologue: old.monologue, version: old.version + 1);
    }
  }

  static Future<void> deleteScope(DatabaseExecutor txn, String scope) async {
    await txn.delete('recall_atoms', where: 'scope = ?', whereArgs: [scope]);
    await txn.delete('recall_profiles', where: 'scope = ?', whereArgs: [scope]);
    await _writeCheckpoint(txn, scope, null);
  }

  void scopeDeleted(String scope) {
    publishCheckpoint(scope, null);
    _profiles.remove(scope);
    _atomsChanged();
    _atoms.removeWhere((_, atom) => atom.scope == scope);
  }

  Map<String, dynamic> exportScope(String scope) => {
        if (_checkpoints[scope] case final value?) 'checkpoint': value.toJson(),
        if (_profiles[scope] case final value?) 'profile': value.toJson(),
        'atoms': [for (final atom in atoms(scope)) atom.toJson()],
      };

  /// Validation happens before replacing a chat. Restore keeps its memories,
  /// cursor and summary in the same commit as the newly accepted transcript.
  RecallScope readScope(String scope, Object? raw, {Chat? chat}) {
    if (raw == null) return const RecallScope();
    final json = _object(raw);
    final atoms = [
      for (final value in json['atoms'] as List? ?? [])
        RecallAtom.fromJson(_object(value))
    ];
    // Restored cards can predate a capacity reduction. Only new writes are capped.
    if (atoms.any((a) => a.scope != scope) ||
        atoms.map((a) => a.id).toSet().length != atoms.length ||
        atoms.any((a) => (_atoms[a.id]?.scope ?? scope) != scope)) {
      throw const FormatException('Invalid recall scope');
    }
    var profile = json['profile'] == null
        ? null
        : RecallProfile.fromJson(_object(json['profile']));
    if (profile != null && profile.scope != scope) {
      throw const FormatException('Invalid profile scope');
    }
    if (profile != null &&
        profile.distilledThrough.isNotEmpty &&
        (chat == null ||
            !chat.msgs.any((m) => m.id == profile!.distilledThrough))) {
      profile = RecallProfile(scope,
          core: profile.core,
          monologue: profile.monologue,
          version: profile.version);
    }
    final checkpoint = chat == null || json['checkpoint'] == null
        ? null
        : readCheckpoint(json['checkpoint'], chat);
    return RecallScope(atoms: atoms, profile: profile, checkpoint: checkpoint);
  }

  static Future<void> writeScope(
      DatabaseExecutor txn, String scope, RecallScope data) async {
    await deleteScope(txn, scope);
    for (final atom in data.atoms) {
      await writeAtom(txn, atom);
    }
    if (data.profile case final profile?) await writeProfile(txn, profile);
    if (data.checkpoint case final checkpoint?) {
      await _writeCheckpoint(txn, scope, checkpoint);
    }
  }

  void publishScope(String scope, RecallScope data) {
    scopeDeleted(scope);
    if (data.profile case final profile?) _profiles[scope] = profile;
    for (final atom in data.atoms) {
      _atomsChanged();
      _atoms[atom.id] = atom;
    }
    publishCheckpoint(scope, data.checkpoint);
  }

  Future<void> restoreGlobal(Object raw, {required bool overwrite}) async {
    const scope = globalRecallScope;
    final incoming = readScope(scope, raw);
    final current = atoms(scope);
    final existing = current.map((a) => a.id).toSet();
    final data = overwrite
        ? incoming
        : RecallScope(
            atoms: [
              ...current,
              ...incoming.atoms.where((a) => !existing.contains(a.id))
            ],
            profile: _profiles[scope] ?? incoming.profile,
          );
    await _db.transaction((txn) => writeScope(txn, scope, data));
    publishScope(scope, data);
  }

  static Future<void> writeAtom(DatabaseExecutor db, RecallAtom atom) async {
    await db.insert('recall_atoms', {
      'id': atom.id,
      'scope': atom.scope,
      'kind': atom.kind.name,
      'text': atom.text,
      'triggers': jsonEncode(atom.triggers),
      'locked': atom.locked ? 1 : 0,
      'always_on': atom.alwaysOn ? 1 : 0,
      'version': atom.version,
      'created_at': atom.createdAt,
      'updated_at': atom.updatedAt,
    });
  }

  static Future<void> writeProfile(
      DatabaseExecutor db, RecallProfile profile) async {
    await db.insert(
        'recall_profiles',
        {
          'scope': profile.scope,
          'core': profile.core,
          'monologue': profile.monologue,
          'distilled_through': profile.distilledThrough,
          'distilled_at': profile.distilledAt,
          'version': profile.version,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Map<String, dynamic> _object(Object? raw) =>
      ((raw is String ? jsonDecode(raw) : raw) as Map).cast<String, dynamic>();
}

class RecallScope {
  const RecallScope({this.atoms = const [], this.profile, this.checkpoint});
  final List<RecallAtom> atoms;
  final RecallProfile? profile;
  final Compaction? checkpoint;
}

class RecallConflict implements Exception {
  const RecallConflict();
}

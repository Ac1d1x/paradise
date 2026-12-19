import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'world_book.dart';

/// Where the records live in preferences.
const _booksKey = 'world_books';

/// Budget setting, in kilo characters, capped by [WorldStore.maxBudgetK].
const _budgetKey = 'world_budget_chars';

/// Owner of every world book in the app.
///
/// Books are global; the per persona selection lives on the persona itself
/// (`worldBookIds`), the same split the skill store already uses, so one
/// book can serve several roles and a restored chat keeps its binding.
///
/// Everything is one JSON list in SharedPreferences. A world book is a
/// user-authored artefact of a few kilobytes at most, unlike message
/// history, so a dedicated database would buy nothing.
class WorldStore extends ChangeNotifier {
  WorldStore._(this._sp);

  final SharedPreferences _sp;

  final List<WorldBook> _books = [];
  var _lastIdMicros = 0;
  bool _loadReliable = true;

  /// The in-memory view, ordered by name.
  List<WorldBook> get books =>
      List.unmodifiable(_books.map((book) => book.copy()));

  /// False means the stored world-book section could not be read completely.
  /// Automatic backups must not treat the in-memory fallback as authoritative.
  bool get loadReliable => _loadReliable;

  /// Budget in kilo characters. [unlimited] disables the cap, any other value
  /// is 1..maxBudgetK. Unlimited is a user choice with a warning attached:
  /// everything that fires goes in, and a world large enough to need it
  /// usually pays for it in attention.
  int budgetK = 4;

  /// The "no cap" value of [budgetK].
  static const int unlimited = 0;

  bool get budgetUnlimited => budgetK <= unlimited;

  /// The character cap the injector enforces.
  ///
  /// Unlimited is not infinity but a number no authored world can reach, so
  /// `_assemble` keeps its plain int comparison instead of branching on a
  /// flag, and a restored snapshot from before the option existed loads as
  /// the cap it always had.
  static const int _unlimitedBudgetChars = 1 << 62;

  int get budgetChars =>
      budgetUnlimited ? _unlimitedBudgetChars : budgetK * 1000;
  int get maxBudgetK => 64;

  static Future<WorldStore> load(SharedPreferences sp) async {
    final store = WorldStore._(sp);
    final raw = sp.get(_booksKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw as String);
        if (decoded is! List) {
          throw const FormatException('world books are not a list');
        }
        for (final e in decoded) {
          try {
            if (e is! Map) {
              throw const FormatException('a world book is not an object');
            }
            final b = WorldBook.fromJson(Map<String, dynamic>.from(e));
            if (b.id.isEmpty || b.name.isEmpty) {
              throw const FormatException('a world book has no id or name');
            }
            _validateEntries(b);
            store._books.add(b);
          } catch (_) {
            store._loadReliable = false;
          }
        }
      } catch (_) {
        // Keep the in-memory view empty and mark it unreliable. Backups use
        // this bit to preserve the last known-good archive.
        store._loadReliable = false;
      }
    }
    store._books.sort((a, b) => a.name.compareTo(b.name));
    final budget = sp.get(_budgetKey);
    if (budget != null && budget is! int) store._loadReliable = false;
    store.budgetK = (budget is int ? budget : 4)
        .clamp(WorldStore.unlimited, store.maxBudgetK);
    return store;
  }

  WorldBook? byId(String id) {
    final needle = id.trim();
    for (final b in _books) {
      if (b.id == needle) return b.copy();
    }
    return null;
  }

  /// The books [ids] names, in the order the ids list gives them, skipping
  /// unknown and disabled ones. Null and empty both mean "no world", which
  /// is what every persona written before the world book expects.
  List<WorldBook> resolve(List<String>? ids) {
    if (ids == null) return const [];
    final out = <WorldBook>[];
    for (final id in ids) {
      final b = byId(id);
      if (b != null && b.enabled) out.add(b);
    }
    return out;
  }

  /// Total entry count across every book, for the settings row subtitle.
  int get entryCount => _books.fold(0, (a, b) => a + b.entries.length);

  // ------------------------------------------------------------- mutation

  /// Creates a book and persists it. Entries may be seeded right away, which
  /// is what the character card migration uses.
  Future<WorldBook> create({
    required String name,
    BookKind kind = BookKind.general,
    String description = '',
    List<WorldEntry> entries = const [],
  }) async {
    _requireCompleteBooks();
    final now = DateTime.now().millisecondsSinceEpoch;
    final book = WorldBook(
      id: _allocate('wb'),
      name: name.trim().isEmpty ? 'World' : name.trim(),
      description: description.trim(),
      kind: kind,
      entries: entries,
      createdAt: now,
      updatedAt: now,
    );
    await put(book);
    return book;
  }

  Future<void>? _tail;
  Future<T> _serial<T>(Future<T> Function() edit) {
    final job = (_tail ?? Future<void>.value()).then((_) => edit());
    final done = job.then<void>((_) {}, onError: (Object _) {});
    _tail = done;
    return job.whenComplete(() {
      if (identical(_tail, done)) _tail = null;
    });
  }

  final _drafts = <(String, String), WorldEntry>{};
  void stage(String bookId, WorldEntry entry) {
    _drafts[(bookId, entry.id)] = entry.copy();
  }

  WorldEntry? draft(String bookId, String entryId) =>
      _drafts[(bookId, entryId)]?.copy();

  Future<void> flush() => _serial(() async {
        if (_drafts.isEmpty) return;
        _requireCompleteBooks();
        final pending = Map.of(_drafts);
        final next = [..._books];
        for (final item in pending.entries) {
          _editEntry(next, item.key.$1, item.key.$2, item.value);
        }
        await _save(next);
        for (final item in pending.entries) {
          if (identical(_drafts[item.key], item.value)) {
            _drafts.remove(item.key);
          }
        }
      });

  Future<void> remove(String id) => _serial(() async {
        _requireCompleteBooks();
        await _save(_books.where((b) => b.id != id).toList());
        _drafts.removeWhere((key, _) => key.$1 == id);
      });

  Future<void> put(WorldBook book) {
    final snapshot = book.copy();
    return _serial(() async {
      _requireCompleteBooks();
      _validateEntries(snapshot);
      snapshot.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await _save([..._books.where((b) => b.id != snapshot.id), snapshot]);
    });
  }

  Future<void> setEnabled(String id, bool enabled) => _serial(() async {
        _requireCompleteBooks();
        final book = byId(id);
        if (book == null || book.enabled == enabled) return;
        book.enabled = enabled;
        book.updatedAt = DateTime.now().millisecondsSinceEpoch;
        await _save([for (final b in _books) b.id == id ? book : b]);
      });

  Future<void> setBudget(int kiloChars) => _serial(() async {
        final next = kiloChars.clamp(WorldStore.unlimited, maxBudgetK);
        if (next == budgetK) return;
        await _persistBudget(next);
        budgetK = next;
        notifyListeners();
      });

  Future<void> _persistBudget(int value) async {
    try {
      if (!await _sp.setInt(_budgetKey, value)) {
        throw StateError('World budget write failed');
      }
    } catch (_) {
      await _sp.reload();
      rethrow;
    }
  }

  Future<void> upsertEntry(String bookId, WorldEntry entry) {
    stage(bookId, entry);
    return flush();
  }

  Future<void> removeEntry(String bookId, String entryId) => _serial(() async {
        _requireCompleteBooks();
        final next = [..._books];
        _editEntry(next, bookId, entryId, null);
        await _save(next);
        _drafts.remove((bookId, entryId));
      });

  void _editEntry(
      List<WorldBook> books, String bookId, String id, WorldEntry? entry) {
    if (id.trim().isEmpty) {
      throw const FormatException('Missing world entry ID');
    }
    final index = books.indexWhere((b) => b.id == bookId);
    if (index < 0) return;
    final book = books[index] = books[index].copy();
    final at = book.entries.indexWhere((e) => e.id == id);
    if (entry == null) {
      if (at >= 0) book.entries.removeAt(at);
    } else if (at >= 0) {
      book.entries[at] = entry;
    } else {
      book.entries.add(entry);
    }
    book.updatedAt = DateTime.now().millisecondsSinceEpoch;
  }

  static void _validateEntries(WorldBook book) {
    final ids = <String>{};
    for (final entry in book.entries) {
      if (entry.id.trim().isEmpty || !ids.add(entry.id)) {
        throw const FormatException('Missing or duplicate world entry ID');
      }
    }
  }

  /// A fresh entry id, not yet attached to any book.
  String newEntryId() => _allocate('we');

  String _allocate(String prefix) {
    final now = DateTime.now().microsecondsSinceEpoch;
    var micros = now > _lastIdMicros ? now : _lastIdMicros + 1;
    while (true) {
      final id = '${prefix}_${micros.toRadixString(36)}';
      final taken = _books.any((book) =>
          book.id == id || book.entries.any((entry) => entry.id == id));
      if (!taken) {
        _lastIdMicros = micros;
        return id;
      }
      micros++;
    }
  }

  /// Exports all books and the prompt budget for v2 backups.
  Map<String, dynamic> exportBackupJson() => {
        'budgetK': budgetK,
        'items': [for (final b in _books) b.toJson()],
      };

  /// Restores books and optional prompt budget from a v2 backup section.
  /// Returns the number of books applied (added or replaced).
  Future<int> importBackupJson(
    Map<String, dynamic> raw, {
    required bool overwrite,
    void Function(String)? conflict,
    Future<void> Function()? commit,
  }) =>
      _serial(() async {
        final incoming = <WorldBook>[];
        final items = raw['items'];
        if (items is! List) {
          throw const FormatException(
              'world books items are missing or invalid');
        }
        final incomingIds = <String>{};
        for (final row in items) {
          if (row is! Map) {
            throw const FormatException('a world book item is not an object');
          }
          try {
            final b = WorldBook.fromJson(Map<String, dynamic>.from(row));
            if (b.id.isEmpty || b.name.isEmpty || !incomingIds.add(b.id)) {
              throw const FormatException('a world book item is invalid');
            }
            _validateEntries(b);
            incoming.add(b);
          } catch (_) {
            throw const FormatException('a world book item could not be read');
          }
        }

        if (!overwrite) _requireCompleteBooks();
        final next = <WorldBook>[if (!overwrite) ..._books];
        final seen = {for (final b in next) b.id};
        var applied = 0;
        for (final book in incoming) {
          if (seen.add(book.id)) {
            next.add(book);
            applied++;
          } else {
            conflict?.call(book.id);
          }
        }
        final rawBudget = raw['budgetK'];
        final budget =
            rawBudget is num && (overwrite || !_sp.containsKey(_budgetKey))
                ? rawBudget.toInt().clamp(WorldStore.unlimited, maxBudgetK)
                : budgetK;
        if (overwrite || applied > 0 || budget != budgetK) {
          await _save(next, budget: budget, commit: commit);
        } else {
          await commit?.call();
        }
        return applied;
      });

  void _requireCompleteBooks() {
    if (!_loadReliable) {
      throw StateError(
          'world books could not be loaded reliably; refusing to overwrite them');
    }
  }

  Future<void> _save(List<WorldBook> next,
      {int? budget, Future<void> Function()? commit}) async {
    next.sort((a, b) => a.name.compareTo(b.name));
    final previous = _sp.getString(_booksKey);
    final oldBudget = _sp.getInt(_budgetKey);
    final changeBudget = budget != null && budget != budgetK;
    var written = false;
    try {
      if (changeBudget) await _persistBudget(budget);
      written = await _sp.setString(
          _booksKey, jsonEncode(next.map((b) => b.toJson()).toList()));
      if (!written) throw StateError('World book write failed');
      await commit?.call();
    } catch (_) {
      if (written) {
        final restored = previous == null
            ? await _sp.remove(_booksKey)
            : await _sp.setString(_booksKey, previous);
        if (!restored) _loadReliable = false;
      }
      if (changeBudget) {
        if (oldBudget == null) {
          await _sp.remove(_budgetKey);
        } else {
          await _persistBudget(oldBudget);
        }
      }
      await _sp.reload();
      rethrow;
    }
    _books
      ..clear()
      ..addAll(next);
    budgetK = budget ?? budgetK;
    _loadReliable = true;
    notifyListeners();
  }
}

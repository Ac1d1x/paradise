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
  List<WorldBook> get books => List.unmodifiable(_books);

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
      if (b.id == needle) return b;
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
    _books.add(book);
    _books.sort((a, b) => a.name.compareTo(b.name));
    await _save();
    return book;
  }

  Future<void> remove(String id) async {
    _requireCompleteBooks();
    final at = _books.indexWhere((b) => b.id == id);
    if (at < 0) return;
    _books.removeAt(at);
    await _save();
  }

  /// Replaces a book wholesale: the editor page saves the whole object it
  /// came in with, renames and entry edits land in one write.
  Future<void> put(WorldBook book) async {
    _requireCompleteBooks();
    final at = _books.indexWhere((b) => b.id == book.id);
    if (at < 0) {
      _books.add(book);
    } else {
      book.updatedAt = DateTime.now().millisecondsSinceEpoch;
      _books[at] = book;
    }
    _books.sort((first, second) => first.name.compareTo(second.name));
    await _save();
  }

  Future<void> setEnabled(String id, bool enabled) async {
    _requireCompleteBooks();
    final book = byId(id);
    if (book == null || book.enabled == enabled) return;
    book.enabled = enabled;
    book.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await _save();
  }

  Future<void> setBudget(int kiloChars) async {
    final next = kiloChars.clamp(WorldStore.unlimited, maxBudgetK);
    if (next == budgetK) return;
    budgetK = next;
    await _sp.setInt(_budgetKey, next);
    notifyListeners();
  }

  /// Adds or replaces one entry inside its book. Used by the editor and by
  /// the world book tool.
  Future<void> upsertEntry(String bookId, WorldEntry entry) async {
    _requireCompleteBooks();
    final book = byId(bookId);
    if (book == null) return;
    final at = book.entries.indexWhere((e) => e.id == entry.id);
    if (at >= 0) {
      book.entries[at] = entry;
    } else {
      book.entries.add(entry);
    }
    book.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await _save();
  }

  Future<void> removeEntry(String bookId, String entryId) async {
    _requireCompleteBooks();
    final book = byId(bookId);
    if (book == null) return;
    book.entries.removeWhere((e) => e.id == entryId);
    book.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await _save();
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
  }) async {
    final incoming = <WorldBook>[];
    final items = raw['items'];
    if (items is! List) {
      throw const FormatException('world books items are missing or invalid');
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
        incoming.add(b);
      } catch (_) {
        throw const FormatException('a world book item could not be read');
      }
    }

    if (!overwrite) _requireCompleteBooks();
    var changed = false;
    var applied = 0;
    if (overwrite) {
      if (!_loadReliable || _books.isNotEmpty || incoming.isNotEmpty) {
        _books
          ..clear()
          ..addAll(incoming)
          ..sort((a, b) => a.name.compareTo(b.name));
        applied = incoming.length;
        changed = true;
      }
    } else {
      final seen = {for (final b in _books) b.id};
      for (final b in incoming) {
        if (seen.add(b.id)) {
          _books.add(b);
          applied++;
          changed = true;
        }
      }
      if (applied > 0) _books.sort((a, b) => a.name.compareTo(b.name));
    }

    final rawBudget = raw['budgetK'];
    if (rawBudget is num && (overwrite || !_sp.containsKey(_budgetKey))) {
      final next = rawBudget.toInt().clamp(WorldStore.unlimited, maxBudgetK);
      if (next != budgetK) {
        budgetK = next;
        await _sp.setInt(_budgetKey, next);
        changed = true;
      }
    }

    if (changed) await _save();
    return applied;
  }

  void _requireCompleteBooks() {
    if (!_loadReliable) {
      throw StateError(
          'world books could not be loaded reliably; refusing to overwrite them');
    }
  }

  Future<void> _save() async {
    try {
      final saved = await _sp.setString(
          _booksKey, jsonEncode([for (final b in _books) b.toJson()]));
      if (!saved) throw StateError('World book write failed');
      _loadReliable = true;
    } catch (_) {
      // The in-memory list is usable for this process, but it is not safe to
      // export as a durable snapshot until a preference write succeeds.
      _loadReliable = false;
      notifyListeners();
      rethrow;
    }
    notifyListeners();
  }
}

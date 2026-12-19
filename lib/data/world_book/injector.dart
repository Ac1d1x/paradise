import 'dart:math' as math;

import 'world_book.dart';
// Which lore entries fire for one request, and where they land.
//
// The pipeline, in order:
//
//   1. key match      (literal, whole word, or regex, case sensitivity)
//   2. secondary gate (any / not any / all / not all)
//   3. probability    (a rolled chance per entry, reproducible via the seed)
//   4. group scoring  (one winner per inclusion group per book)
//   5. recursion      (newly fired content is scanned for further keys)
//   6. budget         (priority keeps the survivors inside the character cap)
//
// Steps 1 to 4 are the SillyTavern behaviour. Step 5 is what makes a world
// feel connected instead of a bag of independent triggers, and step 6 is
// the guard that keeps a big world from crowding out the conversation.

/// Result of one evaluation, including what was dropped, so the test sandbox
/// in the UI can explain itself.
class WorldEval {
  WorldEval(this.context, this.dropped, this.recursionPasses);

  final WorldContext context;

  /// Hits lost to the budget, ranked as they were dropped.
  final List<WorldHit> dropped;

  /// How many extra passes the recursion ran, 0 when nothing chained.
  final int recursionPasses;

  int get spent => context.dynamicChars;
}

class WorldInjector {
  const WorldInjector._();

  /// Evaluates [books] against [recentMessages], where index 0 is the oldest
  /// message of the window.
  ///
  /// [rng] is seeded by the caller so the same chat and turn replay the same
  /// dice; pass null for a fresh one.
  static WorldEval evaluate(
    List<WorldBook> books, {
    required List<String> recentMessages,
    math.Random? rng,
    int budgetChars = 4000,
    int maxRecursion = 2,
  }) {
    final dice = rng ?? math.Random();
    final evaluated = <WorldHit>{};
    final windows = <int, String>{};
    final windowsLower = <(int, int), String>{};
    var hits = <WorldHit>[];
    var chained = '';
    var passes = 0;
    for (var pass = 0; pass <= maxRecursion; pass++) {
      passes = pass;
      final added = <WorldHit>[];
      for (final book in books) {
        if (!book.enabled) continue;
        for (final entry in book.entries) {
          if (!entry.enabled || entry.content.trim().isEmpty) continue;
          final hit = WorldHit(book, entry);
          if (evaluated.contains(hit)) continue;
          if (!entry.constant) {
            final text = pass == 0
                ? windows.putIfAbsent(
                    entry.scanDepth,
                    () =>
                        scanWindow(recentMessages, entry.scanDepth).join('\n'))
                : chained;
            final literal = !entry.caseSensitive && !entry.useRegex && !entry.matchWholeWords;
            final window = literal
                ? windowsLower.putIfAbsent((pass, pass == 0 ? entry.scanDepth : 0), text.toLowerCase)
                : text;
            if (!_fires(entry, window)) continue;
          }
          // A matched entry rolls once, even if another pass mentions its key.
          evaluated.add(hit);
          if (entry.constant || _rolls(entry, dice)) added.add(hit);
        }
      }
      if (added.isEmpty) break;
      final previous = hits.toSet();
      hits = _pickGroups([...hits, ...added]);
      if (pass == maxRecursion) break;
      chained = [
        for (final hit in hits)
          if (!hit.constant && !previous.contains(hit)) hit.entry.content
      ].join('\n');
      if (chained.isEmpty) break;
    }
    return _assemble(hits, budgetChars, passes);
  }

  /// Whether [entry]'s keys fire against [text].
  static bool _fires(WorldEntry e, String text) {
    if (!e.hasKeys) return false;
    final primary = e.keys.map((k) => k.trim()).where((k) => k.isNotEmpty);
    if (!primary.any((k) => _matches(k, text, e))) return false;
    final secondary = e.secondaryKeys
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty)
        .toList();
    if (secondary.isEmpty) return true;
    bool anyHit() => secondary.any((k) => _matches(k, text, e));
    bool allHit() => secondary.every((k) => _matches(k, text, e));
    return switch (e.logic) {
      KeyLogic.anySecondary => anyHit(),
      KeyLogic.notAnySecondary => !anyHit(),
      KeyLogic.allSecondary => allHit(),
      KeyLogic.notAllSecondary => !allHit(),
    };
  }

  // Include mode and case in the key. Edited patterns compile lazily and
  // the oldest entries age out even when the user imports new books.
  static final _patterns = <(String, bool, bool), RegExp?>{};

  static bool _matches(String key, String text, WorldEntry e) {
    if (e.useRegex || e.matchWholeWords) {
      final cacheKey = (key, e.caseSensitive, e.useRegex);
      final regex = _patterns.putIfAbsent(cacheKey, () {
        final pattern = e.useRegex
            ? key
            : '(?<![A-Za-z0-9_])(?:${RegExp.escape(key)})(?![A-Za-z0-9_])';
        try {
          return RegExp(pattern, caseSensitive: e.caseSensitive);
        } on FormatException {
          return null;
        }
      });
      if (_patterns.length > 1024) _patterns.remove(_patterns.keys.first);
      if (regex != null) return regex.hasMatch(text);
    }
    if (e.caseSensitive) return text.contains(key);
    final lower = e.useRegex || e.matchWholeWords ? text.toLowerCase() : text;
    return lower.contains(key.toLowerCase());
  }

  static bool _rolls(WorldEntry e, math.Random dice) {
    if (e.probability >= 1) return true;
    if (e.probability <= 0) return false;
    return dice.nextDouble() < e.probability;
  }

  /// Keeps one winner per inclusion group: the highest weight, then the
  /// highest priority, then the earliest entry. Entries without a group all
  /// stay.
  static List<WorldHit> _pickGroups(List<WorldHit> hits) {
    // Constants never compete with dynamic entries for an inclusion slot:
    // a lucky keyword hit must not knock a pinned fact out of the prefix.
    final grouped = hits
        .where((h) => !h.constant && h.entry.inclusionGroup.trim().isNotEmpty)
        .toList();
    if (grouped.length <= 1) return hits;
    final winners = <(String, String), WorldHit>{};
    for (final h in grouped) {
      final g = (h.book.id, h.entry.inclusionGroup.trim());
      final prev = winners[g];
      if (prev == null || _beats(h.entry, prev.entry)) winners[g] = h;
    }
    final keep = winners.values.toSet();
    return [
      for (final h in hits)
        if (h.constant ||
            h.entry.inclusionGroup.trim().isEmpty ||
            keep.contains(h))
          h
    ];
  }

  static bool _beats(WorldEntry a, WorldEntry b) {
    if (a.groupWeight != b.groupWeight) return a.groupWeight > b.groupWeight;
    if (a.priority != b.priority) return a.priority > b.priority;
    return false;
  }

  /// Sorts into the request slots and enforces the budget. Constant entries
  /// are kept even when the budget is blown: the facts the author marked
  /// must-never-miss are precisely the ones that must never be dropped.
  static WorldEval _assemble(List<WorldHit> hits, int budgetChars, int passes) {
    final sorted = [...hits]
      ..sort((a, b) => b.entry.priority.compareTo(a.entry.priority));
    final kept = <WorldHit>[];
    final dropped = <WorldHit>[];
    var spent = 0;
    for (final h in sorted) {
      if (h.constant || spent + h.entry.budgetCost <= budgetChars) {
        kept.add(h);
        if (!h.constant) spent += h.entry.budgetCost;
      } else {
        dropped.add(h);
      }
    }

    List<WorldHit> slot(EntryPosition p) => [
          for (final h in kept)
            if (h.entry.position == p) h
        ];
    return WorldEval(
      WorldContext(
        beforeChar: slot(EntryPosition.beforeChar),
        afterChar: slot(EntryPosition.afterChar),
        bottomNote: slot(EntryPosition.bottomNote),
        atDepth: slot(EntryPosition.atDepth),
      ),
      dropped,
      passes,
    );
  }

  /// Deterministic seed for one chat and turn, so a probability entry rolls
  /// the same way for the same request when the request is retried.
  static int seedFor(String chatId, int turn) =>
      chatId.hashCode ^ (turn * 7919);
}

/// The last [depth] messages of a window, oldest first. 0 means all of them.
List<String> scanWindow(List<String> recentMessages, int depth) {
  if (depth <= 0 || depth >= recentMessages.length) return recentMessages;
  return recentMessages.sublist(recentMessages.length - depth);
}

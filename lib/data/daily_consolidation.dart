import 'package:shared_preferences/shared_preferences.dart';

import 'ai/compaction.dart';
import 'ai/conversation_model.dart' show ModelRef;
import 'dart:async';
import 'ai_config.dart';
import 'human/engine/memory_distiller.dart';
import 'human/memory.dart';
import 'models.dart';

/// Summary of one daily first-open consolidation pass.
class DailyConsolidationReport {
  const DailyConsolidationReport({
    required this.ran,
    this.compactedChats = 0,
    this.distilledChats = 0,
  });

  static const skipped = DailyConsolidationReport(ran: false);

  final bool ran;
  final int compactedChats;
  final int distilledChats;
}

/// Runs at most once per local calendar day on first open / foreground resume,
/// compacting eligible uncompacted history and distilling companion memory
/// while caches are already cold overnight.
class DailyConsolidator {
  DailyConsolidator({
    required this.prefs,
    required this.nowMs,
    required this.ai,
    required this.compactionSettings,
    required this.humanOn,
    required this.memory,
    required this.distiller,
    required this.chats,
    required this.isBusy,
    required this.leadModelFor,
    required this.uncompactedSlice,
    required this.compactChat,
    required this.distillChat,
  });

  static const prefKey = 'daily.consolidation.date';

  /// Minimum uncompacted slice (beyond the newest verbatim tail) worth
  /// compacting on a daily open pass.
  static const int minCompactMessages = 6;
  static const int minCompactMessagesForce = 12;
  static const int minCompactChars = 1200;

  /// Minimum undistilled messages and text length worth distilling daily.
  static const int minDistillMessages = 4;
  static const int minDistillChars = 200;

  final SharedPreferences prefs;
  final int Function() nowMs;
  final AiConfig? Function() ai;
  final CompactionSettings Function() compactionSettings;
  final bool Function() humanOn;
  final ExternalMemory? Function() memory;
  final MemoryDistiller distiller;
  final Iterable<Chat> Function() chats;
  final bool Function(Chat chat) isBusy;
  final ModelRef? Function(Chat chat) leadModelFor;
  final List<HistoryItem> Function(Chat chat) uncompactedSlice;
  final Future<bool> Function(Chat chat, ModelRef? fallback) compactChat;
  final Future<bool> Function(Chat chat, ModelRef? fallback) distillChat;

  bool _running = false;
  final _active = <String, Completer<void>>{};
  Future<void>? pending(String id) => _active[id]?.future;

  static String localDayKey(int epochMs) {
    final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  static bool isWorthCompacting(List<HistoryItem> slice) {
    final turns = countTurns(slice.map((item) => item.role == 'user'));
    if (turns >= minCompactMessagesForce) return true;
    if (turns < minCompactMessages) return false;
    final chars = slice.fold<int>(0, (sum, item) => sum + item.content.length);
    return chars >= minCompactChars;
  }

  Future<DailyConsolidationReport> runIfDue({
    bool force = false,
    int? nowMsOverride,
  }) async {
    if (_running) return DailyConsolidationReport.skipped;
    final cfg = ai();
    if (cfg == null) return DailyConsolidationReport.skipped;

    final today = localDayKey(nowMsOverride ?? nowMs());
    if (!force && prefs.getString(prefKey) == today) {
      return DailyConsolidationReport.skipped;
    }

    final cp = compactionSettings();
    if (!force && !cp.dailyEnabled) {
      return DailyConsolidationReport.skipped;
    }
    final humanEnabled = humanOn();
    final mem = memory();
    var completed = true;
    final snapshot = [...chats()];

    final work = <(Chat, bool, bool, ModelRef?)>[];
    for (final chat in snapshot) {
      final doCompact = (cp.dailyEnabled || cp.enabled) &&
          isWorthCompacting(uncompactedSlice(chat));
      final doDistill = humanEnabled &&
          mem != null &&
          distiller.shouldRun(
            chat,
            mem,
            minNewMessages: minDistillMessages,
            minNewChars: minDistillChars,
          );
      if (!doCompact && !doDistill) continue;
      final lead = leadModelFor(chat);
      if (isBusy(chat) || cfg.summaryTarget(cp, lead) == null) {
        completed = false;
        continue;
      }
      work.add((chat, doCompact, doDistill, lead));
    }

    // If there are chats needing consolidation but no usable model/key is
    // configured yet, do not stamp today so adding a key later still runs.
    if (work.isEmpty && !completed) {
      return DailyConsolidationReport.skipped;
    }

    _running = true;
    var compacted = 0;
    var distilled = 0;
    try {
      for (final (chat, doCompact, doDistill, lead) in work) {
        if (isBusy(chat) || !chats().contains(chat)) {
          completed = false;
          continue;
        }
        final done = _active[chat.id] = Completer<void>();
        try {
          final results = await Future.wait<bool>([
            if (doCompact)
              compactChat(chat, lead).catchError((_) => false)
            else
              Future.value(false),
            if (doDistill)
              distillChat(chat, lead).catchError((_) => false)
            else
              Future.value(false),
          ]);
          if (results[0]) compacted++;
          if (results[1]) distilled++;
          if ((doCompact && !results[0]) || (doDistill && !results[1])) {
            completed = false;
          }
        } finally {
          _active.remove(chat.id);
          done.complete();
        }
      }
      if (completed) await prefs.setString(prefKey, today);
      return DailyConsolidationReport(
        ran: true,
        compactedChats: compacted,
        distilledChats: distilled,
      );
    } finally {
      _running = false;
    }
  }
}

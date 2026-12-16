import 'package:shared_preferences/shared_preferences.dart';

import 'ai/compaction.dart';
import 'ai/conversation_model.dart' show ModelRef;
import 'ai/schema.dart' show findModel, findProvider;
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

  static String localDayKey(int epochMs) {
    final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  static bool isWorthCompacting(List<HistoryItem> slice) {
    if (slice.isEmpty) return false;
    if (slice.length >= minCompactMessagesForce) return true;
    if (slice.length < minCompactMessages) return false;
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
    final snapshot = [...chats()];

    final work = <(Chat, bool, bool, ModelRef?)>[];
    for (final chat in snapshot) {
      if (isBusy(chat)) continue;
      final doCompact =
          (cp.dailyEnabled || cp.enabled) && isWorthCompacting(uncompactedSlice(chat));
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
      if (!_hasRoute(cfg, cp, lead)) continue;
      work.add((chat, doCompact, doDistill, lead));
    }

    // If there are chats needing consolidation but no usable model/key is
    // configured yet, do not stamp today so adding a key later still runs.
    if (work.isEmpty && _anyEligibleIgnoringRoute(snapshot, cp, humanEnabled, mem)) {
      return DailyConsolidationReport.skipped;
    }

    _running = true;
    await prefs.setString(prefKey, today);
    var compacted = 0;
    var distilled = 0;
    try {
      for (final (chat, doCompact, doDistill, lead) in work) {
        if (isBusy(chat)) continue;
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
      }
      return DailyConsolidationReport(
        ran: true,
        compactedChats: compacted,
        distilledChats: distilled,
      );
    } finally {
      _running = false;
    }
  }

  bool _anyEligibleIgnoringRoute(
    List<Chat> snapshot,
    CompactionSettings cp,
    bool humanEnabled,
    ExternalMemory? mem,
  ) {
    for (final chat in snapshot) {
      if (isBusy(chat)) continue;
      if ((cp.dailyEnabled || cp.enabled) && isWorthCompacting(uncompactedSlice(chat))) {
        return true;
      }
      if (humanEnabled &&
          mem != null &&
          distiller.shouldRun(
            chat,
            mem,
            minNewMessages: minDistillMessages,
            minNewChars: minDistillChars,
          )) {
        return true;
      }
    }
    return false;
  }

  static bool _hasRoute(AiConfig cfg, CompactionSettings cp, ModelRef? lead) {
    if (cp.providerId.isNotEmpty && cp.modelId.isNotEmpty) {
      final p = findProvider(cfg.settings, cp.providerId);
      if (p != null &&
          p.enabled &&
          cfg.hasUsableKey(p.id) &&
          findModel(cfg.settings, p.id, cp.modelId) != null) {
        return true;
      }
    }
    if (lead != null) {
      final p = findProvider(cfg.settings, lead.providerId);
      if (p != null && p.enabled && cfg.hasUsableKey(p.id)) return true;
    }
    return false;
  }
}

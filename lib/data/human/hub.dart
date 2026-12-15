import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'engine/proactive_queue.dart';
import 'human_models.dart';
import 'memory.dart';
import 'sticker_lib.dart';

/// Owner of human-domain state: settings, long-term memory, sticker library,
/// and the proactive schedule queue.
///
/// Global tool permissions and MCP servers belong to `ToolCenter`.
/// Each storage slice is persisted independently so a minor mutation never
/// re-encodes unrelated blobs.
class HumanHub extends ChangeNotifier {
  HumanHub._(this._sp);
  final SharedPreferences _sp;

  static const _settingsKey = 'human.settings.v2';
  static const _tasksKey = 'human.tasks.v2';
  // Keep user memory & sticker library keys intact across upgrades.
  static const _memoryKey = 'h_memory';
  static const _stickersKey = 'h_stickers';

  HumanSettings settings = HumanSettings();
  final ExternalMemory memory = ExternalMemory();
  final StickerLib stickers = StickerLib();
  final Scheduler scheduler = Scheduler();

  /// Guards the proactive heartbeat against overlapping ticks.
  bool ticking = false;

  /// Rolling proactive gate log for diagnostics.
  final List<String> gateLog = [];

  /// Cut-off draft text per chat when the user interrupts a streaming turn.
  final Map<String, String> interruptNotes = {};

  /// Notification callbacks wired at startup.
  void Function(String chatId, String msgId, String title, String body)?
      onNotify;
  void Function(String msgId)? onCancelNotify;

  static Future<HumanHub> load(SharedPreferences sp) async {
    final h = HumanHub._(sp);
    try {
      final rawSettings = sp.getString(_settingsKey);
      if (rawSettings != null) {
        h.settings =
            HumanSettings.fromJson(jsonDecode(rawSettings) as Map<String, dynamic>);
      }
      final rawMemory = sp.getString(_memoryKey);
      if (rawMemory != null) {
        h.memory.importAny(jsonDecode(rawMemory), overwrite: true);
      }
      final rawStickers = sp.getString(_stickersKey);
      if (rawStickers != null) {
        h.stickers.importJson(jsonDecode(rawStickers) as List, overwrite: true);
      }
      final rawTasks = sp.getString(_tasksKey);
      if (rawTasks != null) {
        h.scheduler.loadJson(jsonDecode(rawTasks) as List);
      }
    } catch (_) {
      // A corrupted blob must never keep the app from starting.
    }
    return h;
  }

  bool get hasStoredSettings => _sp.containsKey(_settingsKey);

  void saveSettings() =>
      _sp.setString(_settingsKey, jsonEncode(settings.toJson()));

  void saveMemory() => _sp.setString(_memoryKey, jsonEncode(memory.toJson()));

  void saveStickers() =>
      _sp.setString(_stickersKey, jsonEncode(stickers.toJson()));

  void saveTasks() => _sp.setString(_tasksKey, jsonEncode(scheduler.toJson()));

  void save() {
    saveSettings();
    saveMemory();
    saveStickers();
    saveTasks();
  }

  /// Persist only the requested slices (or all when none specified) and notify.
  void changed({
    bool settings = false,
    bool memory = false,
    bool stickers = false,
    bool tasks = false,
  }) {
    final any = settings || memory || stickers || tasks;
    if (!any) {
      save();
    } else {
      if (settings) saveSettings();
      if (memory) saveMemory();
      if (stickers) saveStickers();
      if (tasks) saveTasks();
    }
    notifyListeners();
  }

  void logGate(String line) {
    gateLog.add('${DateTime.now().toIso8601String().substring(11, 19)} $line');
    if (gateLog.length > 120) gateLog.removeAt(0);
  }

  // ----------------------------------------------------------------- backup

  String exportStickers() => const JsonEncoder.withIndent('  ')
      .convert({'kind': 'lib3.stickers', 'version': 1, 'items': stickers.toJson()});

  String exportMemory() => const JsonEncoder.withIndent('  ')
      .convert({'kind': 'lib3.memory', 'version': 2, ...memory.toJson()});

  int importStickers(String raw, {required bool overwrite}) {
    final j = jsonDecode(raw);
    if (j is! Map || j['kind'] != 'lib3.stickers') {
      throw const FormatException('not a sticker export');
    }
    final list = j['items'] as List;
    stickers.importJson(list, overwrite: overwrite);
    changed(stickers: true);
    return list.length;
  }

  int importMemory(String raw, {required bool overwrite}) {
    final j = jsonDecode(raw);
    if (j is! Map || j['kind'] != 'lib3.memory') {
      throw const FormatException('not a memory export');
    }
    final count = memory.importAny(j, overwrite: overwrite);
    changed(memory: true);
    return count;
  }
}

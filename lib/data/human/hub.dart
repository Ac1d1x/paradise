import '../backup/backup.dart';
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

  static const settingsPrefKey = 'human.settings.v2';
  static const tasksPrefKey = 'human.tasks.v2';
  // Keep user memory & sticker library keys intact across upgrades.
  static const memoryPrefKey = 'h_memory';
  static const stickersPrefKey = 'h_stickers';

  static const _settingsKey = settingsPrefKey;
  static const _tasksKey = tasksPrefKey;
  static const _memoryKey = memoryPrefKey;
  static const _stickersKey = stickersPrefKey;

  HumanSettings settings = HumanSettings();
  final ExternalMemory memory = ExternalMemory();
  final StickerLib stickers = StickerLib();
  final Scheduler scheduler = Scheduler();

  /// Guards the proactive heartbeat against overlapping ticks.
  bool ticking = false;

  /// Cut-off draft text per chat when the user interrupts a streaming turn.
  final Map<String, String> interruptNotes = {};

  /// Notification callbacks wired at startup.
  void Function(String chatId, String msgId, String title, String body)?
      onNotify;
  void Function(String msgId)? onCancelNotify;

  static Future<HumanHub> load(SharedPreferences sp) async {
    final h = HumanHub._(sp);
    void loadSlice(String key, void Function(dynamic) apply) {
      try {
        final raw = sp.getString(key);
        if (raw != null) apply(jsonDecode(raw));
      } catch (_) {
        h.loadReliable = false;
      }
    }

    loadSlice(_settingsKey,
        (j) => h.settings = HumanSettings.fromJson(j as Map<String, dynamic>));
    loadSlice(_memoryKey, (j) {
      if (j is! Map && j is! List) {
        throw const FormatException('Invalid memory');
      }
      h.memory.importAny(j, overwrite: true);
    });
    loadSlice(
        _stickersKey, (j) => h.stickers.importJson(j as List, overwrite: true));
    loadSlice(_tasksKey, (j) => h.scheduler.loadJson(j as List));
    return h;
  }

  bool loadReliable = true;
  VoidCallback? onBackupDirty;
  Future<void> Function()? syncNudges;
  final _writes = <String, Future<void>>{};
  final _failed = <String>{};

  Future<void> flush() async {
    while (_writes.isNotEmpty) {
      await Future.wait(_writes.values.toList());
    }
    if (_failed.isNotEmpty) throw StateError('Failed to persist $_failed');
  }

  void removeChat(String chatId) {
    interruptNotes.remove(chatId);
    memory.clearChat(chatId);
    for (final task in scheduler.tasks.where((task) => task.chatId == chatId)) {
      onCancelNotify?.call('task_${task.id}');
    }
    scheduler.tasks.removeWhere((task) => task.chatId == chatId);
    changed(memory: true, tasks: true);
  }

  void _write(String key, Object value) {
    final encoded = jsonEncode(value);
    final prior = _writes[key];
    if (prior == null && !_failed.contains(key) && _sp.get(key) == encoded) {
      return;
    }
    Future<void> persist() async {
      try {
        if (!await _sp.setString(key, encoded)) throw StateError(key);
        _failed.remove(key);
        if (key == _tasksKey) await syncNudges?.call();
      } catch (_) {
        _failed.add(key);
        loadReliable = false;
      }
    }
    final job = prior == null ? persist() : prior.then((_) => persist());
    _writes[key] = job;
    job.whenComplete(() {
      if (identical(_writes[key], job)) _writes.remove(key);
    });
    onBackupDirty?.call();
  }

  bool get hasStoredSettings => _sp.containsKey(_settingsKey);

  void saveSettings() => _write(_settingsKey, settings.toJson());

  void saveMemory() => _write(_memoryKey, memory.toJson());

  void saveStickers() => _write(_stickersKey, stickers.toJson());

  void saveTasks() => _write(_tasksKey, scheduler.toJson());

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

  // ----------------------------------------------------------------- backup

  ({
    Map<String, dynamic> settings,
    Map<String, dynamic> stickers,
    Map<String, dynamic> memory,
    List<dynamic> tasks
  }) exportBackup() => (
        settings: settings.toJson(),
        tasks: scheduler.toJson(),
        stickers: _backupItems('lib3.stickers', stickers.toJson()),
        memory: {'kind': 'lib3.memory', 'version': 2, ...memory.toJson()},
      );
  void importBackup(BackupDoc doc, BackupReport report,
      {required bool overwrite}) {
    final h = this;
    report.stickers = _restoreItems(
      doc.stickers,
      'lib3.stickers',
      h.stickers.items,
      (item) => item.id,
      UserSticker.fromJson,
      report,
      overwrite: overwrite,
    );
    if (doc.memory != null) {
      if (doc.memory!['kind'] != 'lib3.memory') {
        report.warnings.add('lib3.memory was not in the expected shape');
      } else {
        report.memories = h.memory.importAny(doc.memory, overwrite: overwrite);
      }
    }
    var humanTouched = report.stickers > 0 ||
        report.memories > 0 ||
        (overwrite && (doc.stickers != null || doc.memory != null));
    if (doc.human != null) {
      try {
        if (overwrite || !_humanInitialized(h)) {
          h.settings = HumanSettings.fromJson(doc.human!);
          report.human = true;
          humanTouched = true;
        }
      } catch (_) {
        report.warnings.add('the assistant settings, could not be read');
      }
    }
    if (doc.tasks != null) {
      try {
        if (overwrite) {
          h.scheduler.loadJson(doc.tasks!);
          report.tasks = doc.tasks!.length;
          humanTouched = true;
        } else {
          final added = h.scheduler.mergeJson(doc.tasks!);
          if (added > 0) {
            report.tasks = added;
            humanTouched = true;
          }
        }
      } catch (_) {
        report.warnings.add('the scheduled messages, could not be read');
      }
    }
    if (humanTouched) h.changed();
  }

  bool _humanInitialized(HumanHub h) {
    if (h.hasStoredSettings) return true;
    final current = Map<String, dynamic>.from(h.settings.toJson());
    final fresh = HumanSettings().toJson();
    return jsonEncode(current) != jsonEncode(fresh);
  }
}

Map<String, dynamic> _backupItems(
        String kind, List<Map<String, dynamic>> items) =>
    {'kind': kind, 'version': 1, 'items': items};

int _restoreItems<Item>(
  Map<String, dynamic>? section,
  String kind,
  List<Item> target,
  String Function(Item) id,
  Item Function(Map<String, dynamic>) fromJson,
  BackupReport report, {
  required bool overwrite,
}) {
  if (section == null) return 0;
  final items = section['items'];
  if (section['kind'] != kind || items is! List) {
    report.warnings.add('$kind, could not be read');
    return 0;
  }
  final imported = <Item>[];
  final seen = overwrite ? <String>{} : target.map(id).toSet();
  for (final row in items) {
    try {
      final item = fromJson(row as Map<String, dynamic>);
      if (seen.add(id(item))) imported.add(item);
    } catch (_) {
      report.warnings.add('an item in $kind, could not be read');
    }
  }
  if (overwrite && (items.isEmpty || imported.isNotEmpty)) target.clear();
  target.addAll(imported);
  return imported.length;
}

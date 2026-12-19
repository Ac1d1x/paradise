import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme.dart';
import '../ai/compaction_types.dart';
import '../models.dart';
import '../preference_load.dart';
import '../recall/recall_settings.dart';
import '../recall/embedding/embedder.dart';

/// User preferences and transient UI selection detached from the Store facade.
///
/// It owns no chats and no model state. Every mutation notifies through the
/// supplied callback and marks backup data dirty unless the caller says the
/// change is pure UI state.
class StoreSettings with PreferenceLoad {
  StoreSettings({
    required this.prefs,
    required this.notify,
  });

  final SharedPreferences prefs;
  final void Function({bool dataChanged}) notify;

  bool haptics = true;
  bool countMuted = false;
  bool dark = false;
  double textSize = 16;
  double bubbleRadius = 17;

  /// Global chat wallpaper. Empty draws the plain procedural gradient.
  String wallpaperPath = '';
  bool wallpaperBlur = true;
  int? wallpaperColor;
  int wallpaperBubbleGrad = BubbleGrad.medium.index;

  String? openId;
  List<String> recentEmoji = [];
  List<String> recentSearch = [];

  /// Unified process-details visibility model.
  bool showProcessDetails = false;
  bool showThinking = false;
  bool showToolCalls = false;

  /// The peer capability module switches.
  bool baseToolsEnabled = true;
  bool mcpEnabled = true;
  bool skillsEnabled = true;

  bool stripMarkdownInCharacterMode = false;
  CompactionSettings compaction = const CompactionSettings();
  static const _recallKey = 'recall.settings';
  RecallSettings recall = const RecallSettings();
  bool onboarded = false;
  String? localeTag;
  String skippedRelease = '';

  Map<String, dynamic> exportBackup() => {
        'dark': dark,
        'textSize': textSize,
        'bubbleRadius': bubbleRadius,
        'haptics': haptics,
        'countMuted': countMuted,
        'showProcessDetails': showProcessDetails,
        'showThinking': showThinking,
        'showToolCalls': showToolCalls,
        'baseToolsEnabled': baseToolsEnabled,
        'mcpEnabled': mcpEnabled,
        'skillsEnabled': skillsEnabled,
        'stripMarkdownInCharacterMode': stripMarkdownInCharacterMode,
        'compaction': compaction.toJson(),
        'recall': recall.toJson(),
        'locale': localeTag,
        'wallpaperPath': wallpaperPath,
        'wallpaperBlur': wallpaperBlur,
        'wallpaperBubbleGrad': wallpaperBubbleGrad,
        'wallpaperColor': wallpaperColor,
      };

  int importBackup(Map<String, dynamic> settings, {required bool merge}) {
    var n = 0;
    bool keep(String pref) => merge && prefs.containsKey(pref);
    void put<T>(String key, T value, void Function(T) apply, String pref) {
      if (keep(pref)) return;
      final v = settings[key];
      if (v is T && !(merge && v == value)) {
        apply(v);
        n++;
      }
    }

    put('dark', dark, setDark, 'dark');
    put('textSize', textSize, setTextSize, 'textSize');
    put('bubbleRadius', bubbleRadius, setRadius, 'radius');
    put('haptics', haptics, setHaptics, 'haptics');
    put('countMuted', countMuted, setCountMuted, 'countMuted');
    put('showProcessDetails', showProcessDetails, setShowProcessDetails,
        'showProcessDetails');
    put('showThinking', showThinking, setShowThinking, 'showThinking');
    put('showToolCalls', showToolCalls, setShowToolCalls, 'showToolCalls');
    put('baseToolsEnabled', baseToolsEnabled, setBaseToolsEnabled,
        'baseToolsEnabled');
    put('mcpEnabled', mcpEnabled, setMcpEnabled, 'mcpEnabled');
    put('skillsEnabled', skillsEnabled, setSkillsEnabled, 'skillsEnabled');
    put('stripMarkdownInCharacterMode', stripMarkdownInCharacterMode,
        setStripMarkdownInCharacterMode, 'stripMarkdownInCharacterMode');
    if (!keep('compaction.settings') && settings['compaction'] is Map) {
      final incoming = CompactionSettings.fromJson(settings['compaction']);
      final cur = compaction;
      final differs = incoming.enabled != cur.enabled ||
          incoming.dailyEnabled != cur.dailyEnabled ||
          incoming.providerId != cur.providerId ||
          incoming.modelId != cur.modelId ||
          incoming.targetChars != cur.targetChars ||
          incoming.triggerRatio != cur.triggerRatio ||
          incoming.reasoning != cur.reasoning;
      if (!merge || differs) {
        setCompaction(incoming);
        if (differs) n++;
      }
    }
    if (!keep(_recallKey) && settings['recall'] is Map) {
      final incoming = _readRecall(settings['recall']);
      if (incoming != null) {
        final differs = !mapEquals(incoming.toJson(), recall.toJson());
        if (!merge || differs) setRecall(incoming);
        if (differs) n++;
      }
    }
    final locale = settings['locale'];
    final wantedLocale = locale is String && locale.isNotEmpty ? locale : null;
    if (!keep('locale') &&
        !(merge && (wantedLocale == null || wantedLocale == localeTag)) &&
        (locale is String ||
            (settings.containsKey('locale') && locale == null))) {
      setLocale(wantedLocale);
      n++;
    }
    if (!keep('wallpaper')) {
      final wallpaper = settings['wallpaperPath'];
      if (!(merge && wallpaper is String && wallpaper.isEmpty)) {
        put('wallpaperPath', wallpaperPath, setWallpaper, 'wallpaper');
      }
      put('wallpaperBlur', wallpaperBlur, setWallpaperBlur, 'wallpaperBlur');
      put('wallpaperBubbleGrad', wallpaperBubbleGrad, setWallpaperBubbleGrad,
          'wallpaperBubbleGrad');
      final wc = settings['wallpaperColor'];
      final wantedColor = wc is int && wc != 0 ? wc : null;
      if (!keep('wallpaperColor') &&
          !(merge && (wantedColor == null || wantedColor == wallpaperColor)) &&
          (wc is int ||
              (settings.containsKey('wallpaperColor') && wc == null))) {
        setWallpaperColor(wantedColor);
        n++;
      }
    }
    return n;
  }

  void load() {
    haptics = readPref<bool>(prefs, 'haptics') ?? true;
    countMuted = readPref<bool>(prefs, 'countMuted') ?? false;
    showThinking = readPref<bool>(prefs, 'showThinking') ?? false;
    showToolCalls = readPref<bool>(prefs, 'showToolCalls') ?? false;
    showProcessDetails = readPref<bool>(prefs, 'showProcessDetails') ?? false;
    baseToolsEnabled = readPref<bool>(prefs, 'baseToolsEnabled') ?? true;
    mcpEnabled = readPref<bool>(prefs, 'mcpEnabled') ?? true;
    skillsEnabled = readPref<bool>(prefs, 'skillsEnabled') ?? true;
    stripMarkdownInCharacterMode =
        readPref<bool>(prefs, 'stripMarkdownInCharacterMode') ?? false;
    final rawRecall = readPref<String>(prefs, _recallKey);
    if (rawRecall != null) {
      final loaded = _readRecall(rawRecall);
      if (loaded == null) loadReliable = false;
      recall = loaded ?? const RecallSettings();
      RecallEmbeddingRuntime.configureIdleUnloadMinutes(recall.idleUnloadMinutes);
    }
    final rawCompaction = readPref<String>(prefs, 'compaction.settings');
    if (rawCompaction != null) {
      try {
        compaction = CompactionSettings.fromJson(jsonDecode(rawCompaction));
      } catch (_) {
        loadReliable = false;
        compaction = const CompactionSettings();
      }
    } else {
      compaction = const CompactionSettings();
    }
    onboarded = readPref<bool>(prefs, 'onboarded') ?? false;
    dark = readPref<bool>(prefs, 'dark') ?? false;
    textSize = readPref<double>(prefs, 'textSize') ?? 16;
    bubbleRadius = (readPref<double>(prefs, 'radius') ?? 17).clamp(0.0, 17.0);
    wallpaperPath = readPref<String>(prefs, 'wallpaper') ?? '';
    wallpaperBlur = readPref<bool>(prefs, 'wallpaperBlur') ?? true;
    final wc = readPref<int>(prefs, 'wallpaperColor');
    wallpaperColor = wc == null || wc == 0 ? null : wc;
    // Clamped rather than trusted: a value written by a build with more levels
    // than this one would otherwise index off the end of BubbleGrad.values.
    wallpaperBubbleGrad =
        (readPref<int>(prefs, 'wallpaperBubbleGrad') ?? BubbleGrad.medium.index)
            .clamp(0, BubbleGrad.values.length - 1);
    recentEmoji = readPref<List<String>>(prefs, 'recentEmoji') ?? [];
    recentSearch = readPref<List<String>>(prefs, 'recentSearch') ??
        readPref<List<String>>(prefs, 'recentSearches') ??
        [];
    final lang = readPref<String>(prefs, 'locale');
    localeTag = lang == null || lang.isEmpty ? null : lang;
    skippedRelease = readPref<String>(prefs, 'skippedRelease') ?? '';
  }

  bool effectiveProcessDetails(Chat c) =>
      c.persona.processDetails ?? showProcessDetails;
  bool effectiveThinkingFlag(Chat c) => c.persona.thinking ?? showThinking;
  bool effectiveToolCallsFlag(Chat c) =>
      c.persona.showToolCalls ?? showToolCalls;
  bool showThinkingFor(Chat c) =>
      effectiveProcessDetails(c) && effectiveThinkingFlag(c);
  bool showToolCallsFor(Chat c) =>
      effectiveProcessDetails(c) && effectiveToolCallsFlag(c);

  void setHaptics(bool v) {
    haptics = v;
    prefs.setBool('haptics', v);
    notify();
  }

  void setCountMuted(bool v) {
    countMuted = v;
    prefs.setBool('countMuted', v);
    notify();
  }

  void setShowThinking(bool v) {
    showThinking = v;
    prefs.setBool('showThinking', v);
    notify();
  }

  void setShowProcessDetails(bool v) {
    showProcessDetails = v;
    prefs.setBool('showProcessDetails', v);
    if (v && !showThinking && !showToolCalls) {
      showThinking = true;
      showToolCalls = true;
      prefs.setBool('showThinking', true);
      prefs.setBool('showToolCalls', true);
    }
    notify();
  }

  void setShowToolCalls(bool v) {
    showToolCalls = v;
    prefs.setBool('showToolCalls', v);
    notify();
  }

  void setBaseToolsEnabled(bool v) {
    baseToolsEnabled = v;
    prefs.setBool('baseToolsEnabled', v);
    notify();
  }

  void setMcpEnabled(bool v) {
    mcpEnabled = v;
    prefs.setBool('mcpEnabled', v);
    notify();
  }

  void setSkillsEnabled(bool v) {
    skillsEnabled = v;
    prefs.setBool('skillsEnabled', v);
    notify();
  }

  void setStripMarkdownInCharacterMode(bool v) {
    if (stripMarkdownInCharacterMode == v) return;
    stripMarkdownInCharacterMode = v;
    prefs.setBool('stripMarkdownInCharacterMode', v);
    notify();
  }

  RecallSettings? _readRecall(Object? raw) {
    try {
      final data = raw is String ? jsonDecode(raw) : raw;
      return RecallSettings.fromJson(data as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  void setRecall(RecallSettings value) {
    recall = value.copyWith();
    prefs.setString(_recallKey, jsonEncode(recall.toJson()));
    notify();
  }

  void migrateLegacyInnerMonologue(bool? value) {
    if (value == null) return;
    final raw = prefs.getString(_recallKey);
    if (raw != null) {
      try {
        if ((jsonDecode(raw) as Map).containsKey('innerMonologueEnabled')) {
          return;
        }
      } catch (_) {}
    }
    recall = recall.copyWith(innerMonologueEnabled: value);
    prefs.setString(_recallKey, jsonEncode(recall.toJson()));
  }

  void setCompaction(CompactionSettings v) {
    compaction = v;
    prefs.setString('compaction.settings', jsonEncode(v.toJson()));
    notify();
  }

  void setOnboarded(bool v) {
    if (onboarded == v) return;
    onboarded = v;
    prefs.setBool('onboarded', v);
    notify(dataChanged: false);
  }

  void setDark(bool v) {
    dark = v;
    prefs.setBool('dark', v);
    themeCtl.setDark(v);
    notify();
  }

  void setTextSize(double v) {
    textSize = v;
    prefs.setDouble('textSize', v);
    notify();
  }

  void setRadius(double v) {
    bubbleRadius = v.clamp(0.0, 17.0);
    prefs.setDouble('radius', bubbleRadius);
    notify();
  }

  void setWallpaper(String path) {
    final changed = wallpaperPath != path;
    wallpaperPath = path;
    if (path.isEmpty) {
      prefs.remove('wallpaper');
    } else {
      prefs.setString('wallpaper', path);
    }
    if (changed && wallpaperColor != null) {
      setWallpaperColor(null);
      return;
    }
    notify();
  }

  void setWallpaperBlur(bool v) {
    wallpaperBlur = v;
    prefs.setBool('wallpaperBlur', v);
    notify();
  }

  void setWallpaperBubbleGrad(int index) {
    final v = index.clamp(0, BubbleGrad.values.length - 1);
    if (wallpaperBubbleGrad == v) return;
    wallpaperBubbleGrad = v;
    prefs.setInt('wallpaperBubbleGrad', v);
    themeCtl.setAccent(wallpaperColor, BubbleGrad.values[v]);
    notify();
  }

  void setWallpaperColor(int? argb) {
    wallpaperColor = argb;
    if (argb == null) {
      prefs.remove('wallpaperColor');
    } else {
      prefs.setInt('wallpaperColor', argb);
    }
    themeCtl.setAccent(argb, BubbleGrad.values[wallpaperBubbleGrad]);
    notify();
  }

  Locale? get locale => switch (localeTag) {
        'en' => const Locale('en'),
        'zh' => const Locale('zh'),
        'zh_Hant' =>
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        _ => null,
      };

  void setLocale(String? tag) {
    localeTag = tag;
    if (tag == null) {
      prefs.remove('locale');
    } else {
      prefs.setString('locale', tag);
    }
    notify();
  }

  bool isUpdateSkipped(String tag) => tag.isNotEmpty && skippedRelease == tag;

  void setSkippedRelease(String tag) {
    skippedRelease = tag.trim();
    if (skippedRelease.isEmpty) {
      prefs.remove('skippedRelease');
    } else {
      prefs.setString('skippedRelease', skippedRelease);
    }
  }

  List<String> _bump(List<String> l, String v, int cap) {
    final n = [v, ...l.where((e) => e != v)];
    return n.length > cap ? n.sublist(0, cap) : n;
  }

  void pushEmoji(String e) {
    recentEmoji = _bump(recentEmoji, e, 32);
    prefs.setStringList('recentEmoji', recentEmoji);
  }

  void addRecentSearch(String q) {
    final t = q.trim();
    if (t.isEmpty) return;
    recentSearch = _bump(recentSearch, t, 12);
    prefs.setStringList('recentSearch', recentSearch);
    notify();
  }

  void removeRecentSearch(String q) {
    recentSearch = recentSearch.where((e) => e != q).toList();
    prefs.setStringList('recentSearch', recentSearch);
    notify();
  }

  void clearRecentSearch() {
    recentSearch = [];
    prefs.setStringList('recentSearch', recentSearch);
    notify();
  }
}

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme.dart';
import '../ai/compaction_types.dart';
import '../models.dart';

/// User preferences and transient UI selection detached from the Store facade.
///
/// It owns no chats and no model state. Every mutation notifies through the
/// supplied callback and marks backup data dirty unless the caller says the
/// change is pure UI state.
class StoreSettings {
  StoreSettings({
    required this.prefs,
    required this.notify,
    required this.backupDirty,
  });

  final SharedPreferences prefs;
  final void Function({bool dataChanged}) notify;
  final void Function() backupDirty;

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

  /// Unified process-details model. The old `showThinking` / `agentMode`
  /// switches stay readable for old backups, but new UI never conflates
  /// "the model may call tools" with "show the steps".
  bool showProcessDetails = false;
  bool showThinking = false;
  bool showToolCalls = false;

  /// The peer capability module switches.
  bool baseToolsEnabled = true;
  bool mcpEnabled = true;
  bool skillsEnabled = true;

  int agentMaxPass = 8;
  bool stripMarkdownInCharacterMode = false;
  int historyImages = defaultHistoryImages;
  CompactionSettings compaction = const CompactionSettings();
  bool onboarded = false;
  String? localeTag;
  String skippedRelease = '';

  void load() {
    haptics = prefs.getBool('haptics') ?? true;
    countMuted = prefs.getBool('countMuted') ?? false;
    final legacyThinking = prefs.getBool('showThinking') ?? false;
    final legacyAgent = prefs.getBool('agentMode') ?? false;
    showThinking = legacyThinking;
    showToolCalls = prefs.getBool('showToolCalls') ?? legacyAgent;
    showProcessDetails = prefs.getBool('showProcessDetails') ??
        (legacyThinking || legacyAgent);
    baseToolsEnabled = prefs.getBool('baseToolsEnabled') ?? true;
    mcpEnabled = prefs.getBool('mcpEnabled') ?? true;
    skillsEnabled = prefs.getBool('skillsEnabled') ?? true;
    agentMaxPass = prefs.getInt('agentMaxPass') ?? 8;
    stripMarkdownInCharacterMode =
        prefs.getBool('stripMarkdownInCharacterMode') ?? false;
    historyImages = (prefs.getInt('historyImages') ?? defaultHistoryImages)
        .clamp(0, maxHistoryImages);
    final rawCompaction = prefs.getString('compaction.settings');
    if (rawCompaction != null) {
      try {
        compaction = CompactionSettings.fromJson(jsonDecode(rawCompaction));
      } catch (_) {
        compaction = const CompactionSettings();
      }
    } else {
      compaction = const CompactionSettings();
    }
    onboarded = prefs.getBool('onboarded') ?? false;
    dark = prefs.getBool('dark') ?? false;
    textSize = prefs.getDouble('textSize') ?? 16;
    bubbleRadius = prefs.getDouble('radius') ?? 17;
    wallpaperPath = prefs.getString('wallpaper') ?? '';
    wallpaperBlur = prefs.getBool('wallpaperBlur') ?? true;
    final wc = prefs.getInt('wallpaperColor');
    wallpaperColor = wc == null || wc == 0 ? null : wc;
    // Clamped rather than trusted: a value written by a build with more levels
    // than this one would otherwise index off the end of BubbleGrad.values.
    wallpaperBubbleGrad =
        (prefs.getInt('wallpaperBubbleGrad') ?? BubbleGrad.medium.index)
            .clamp(0, BubbleGrad.values.length - 1);
    recentEmoji = prefs.getStringList('recentEmoji') ?? [];
    recentSearch = prefs.getStringList('recentSearch') ??
        prefs.getStringList('recentSearches') ??
        [];
    final lang = prefs.getString('locale');
    localeTag = lang == null || lang.isEmpty ? null : lang;
    skippedRelease = prefs.getString('skippedRelease') ?? '';
  }

  bool effectiveProcessDetails(Chat c) =>
      c.persona.processDetails ?? showProcessDetails;
  bool effectiveThinkingFlag(Chat c) => c.persona.thinking ?? showThinking;
  bool effectiveToolCallsFlag(Chat c) =>
      c.persona.showToolCalls ?? c.persona.agent ?? showToolCalls;
  bool showThinkingFor(Chat c) =>
      effectiveProcessDetails(c) && effectiveThinkingFlag(c);
  bool showToolCallsFor(Chat c) =>
      effectiveProcessDetails(c) && effectiveToolCallsFlag(c);

  void setHaptics(bool v) {
    haptics = v;
    prefs.setBool('haptics', v);
    notify();
    backupDirty();
  }

  void setCountMuted(bool v) {
    countMuted = v;
    prefs.setBool('countMuted', v);
    notify();
    backupDirty();
  }

  void setShowThinking(bool v) {
    showThinking = v;
    prefs.setBool('showThinking', v);
    notify();
    backupDirty();
  }

  void setShowProcessDetails(bool v) {
    showProcessDetails = v;
    prefs.setBool('showProcessDetails', v);
    notify();
    backupDirty();
  }

  void setShowToolCalls(bool v) {
    showToolCalls = v;
    prefs.setBool('showToolCalls', v);
    notify();
    backupDirty();
  }

  void setBaseToolsEnabled(bool v) {
    baseToolsEnabled = v;
    prefs.setBool('baseToolsEnabled', v);
    notify();
    backupDirty();
  }

  void setMcpEnabled(bool v) {
    mcpEnabled = v;
    prefs.setBool('mcpEnabled', v);
    notify();
    backupDirty();
  }

  void setSkillsEnabled(bool v) {
    skillsEnabled = v;
    prefs.setBool('skillsEnabled', v);
    notify();
    backupDirty();
  }

  void setAgentMaxPass(int v) {
    agentMaxPass = v;
    prefs.setInt('agentMaxPass', v);
    notify();
    backupDirty();
  }

  void setStripMarkdownInCharacterMode(bool v) {
    if (stripMarkdownInCharacterMode == v) return;
    stripMarkdownInCharacterMode = v;
    prefs.setBool('stripMarkdownInCharacterMode', v);
    notify();
    backupDirty();
  }

  void setHistoryImages(int v) {
    final clamped = v.clamp(0, maxHistoryImages);
    if (historyImages == clamped) return;
    historyImages = clamped;
    prefs.setInt('historyImages', clamped);
    notify();
    backupDirty();
  }

  void setCompaction(CompactionSettings v) {
    compaction = v;
    prefs.setString('compaction.settings', jsonEncode(v.toJson()));
    notify();
    backupDirty();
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
    backupDirty();
  }

  void setTextSize(double v) {
    textSize = v;
    prefs.setDouble('textSize', v);
    notify();
    backupDirty();
  }

  void setRadius(double v) {
    bubbleRadius = v;
    prefs.setDouble('radius', v);
    notify();
    backupDirty();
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
    backupDirty();
  }

  void setWallpaperBlur(bool v) {
    wallpaperBlur = v;
    prefs.setBool('wallpaperBlur', v);
    notify();
    backupDirty();
  }

  void setWallpaperBubbleGrad(int index) {
    final v = index.clamp(0, BubbleGrad.values.length - 1);
    if (wallpaperBubbleGrad == v) return;
    wallpaperBubbleGrad = v;
    prefs.setInt('wallpaperBubbleGrad', v);
    themeCtl.setAccent(wallpaperColor, BubbleGrad.values[v]);
    notify();
    backupDirty();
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
    backupDirty();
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
    backupDirty();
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

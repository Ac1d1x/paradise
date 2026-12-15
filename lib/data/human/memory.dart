/// External Markdown memory and per-role inner monologue (Codex / Claude Code
/// style).
///
/// The main conversation model never calls a memory tool: it reads these
/// concise Markdown documents from the cache-stable system prefix, while a
/// background distiller updates them asynchronously between bursts.
class ExternalMemory {
  static const int maxGlobalChars = 1500;
  static const int maxRoleChars = 2200;
  static const int maxMonologueChars = 280;

  /// Cross-role user profile (name, routine, preferences, boundaries).
  String globalProfile = '';

  /// Per-chat relationship/experience memory (`chatId -> Markdown text`).
  final Map<String, String> roleNotes = {};

  /// Per-chat current inner monologue (`chatId -> 1-2 first-person sentences`).
  /// Shown transparently to the user on ProfilePage and MemoryPage.
  final Map<String, String> monologues = {};

  /// Per-chat message-id cursor of the newest distilled message.
  final Map<String, String> cursors = {};

  /// Per-chat epoch ms of the last distillation.
  final Map<String, int> updatedAt = {};

  String roleNoteOf(String chatId) => roleNotes[chatId] ?? '';

  String monologueOf(String chatId) => monologues[chatId] ?? '';

  String cursorOf(String chatId) => cursors[chatId] ?? '';

  int updatedAtOf(String chatId) => updatedAt[chatId] ?? 0;

  void setGlobalProfile(String text) {
    globalProfile = _clip(text, maxGlobalChars);
  }

  void setRoleNote(String chatId, String text) {
    final cleaned = _clip(text, maxRoleChars);
    if (cleaned.isEmpty) {
      roleNotes.remove(chatId);
    } else {
      roleNotes[chatId] = cleaned;
    }
  }

  void setMonologue(String chatId, String text) {
    final cleaned = _clip(text, maxMonologueChars);
    if (cleaned.isEmpty) {
      monologues.remove(chatId);
    } else {
      monologues[chatId] = cleaned;
    }
  }

  void setCursor(String chatId, String msgId, {int? now}) {
    if (msgId.trim().isEmpty) {
      cursors.remove(chatId);
    } else {
      cursors[chatId] = msgId.trim();
    }
    updatedAt[chatId] = now ?? DateTime.now().millisecondsSinceEpoch;
  }

  void clearChat(String chatId) {
    roleNotes.remove(chatId);
    monologues.remove(chatId);
    cursors.remove(chatId);
    updatedAt.remove(chatId);
  }

  void clearAll() {
    globalProfile = '';
    roleNotes.clear();
    monologues.clear();
    cursors.clear();
    updatedAt.clear();
  }

  /// Number of non-empty memory documents (global + per-role notes).
  int get documentCount =>
      (globalProfile.trim().isNotEmpty ? 1 : 0) +
      roleNotes.values.where((v) => v.trim().isNotEmpty).length;

  /// Cache-stable prompt block injected into the system prompt for [chatId].
  String buildStaticPrompt(String chatId) {
    final global = globalProfile.trim();
    final role = roleNoteOf(chatId).trim();
    final mono = monologueOf(chatId).trim();
    if (global.isEmpty && role.isEmpty && mono.isEmpty) return '';
    final sections = <String>['# Memory'];
    if (global.isNotEmpty) {
      sections.add('## About the user\n$global');
    }
    if (role.isNotEmpty) {
      sections.add('## Between you and the user\n$role');
    }
    if (mono.isNotEmpty) {
      sections.add('## Your current inner monologue\n$mono');
    }
    return sections.join('\n\n');
  }

  // ----------------------------------------------------------------- storage

  Map<String, dynamic> toJson() => {
        'v': 2,
        'globalProfile': globalProfile,
        'roleNotes': roleNotes,
        'monologues': monologues,
        'cursors': cursors,
        'updatedAt': updatedAt,
      };

  /// Imports either the v2 external-memory document or a legacy v1 item list.
  /// Returns the number of memory sections/entries imported.
  int importAny(Object? raw, {required bool overwrite}) {
    if (raw == null) return 0;
    if (raw is List) {
      return _importLegacyList(raw, overwrite: overwrite);
    }
    if (raw is! Map) return 0;
    final j = raw.cast<String, dynamic>();
    if (j['items'] is List && j['v'] != 2) {
      return _importLegacyList(j['items'] as List, overwrite: overwrite);
    }
    if (overwrite) clearAll();

    var touched = 0;
    final incomingGlobal = _clip('${j['globalProfile'] ?? ''}', maxGlobalChars);
    if (overwrite) {
      globalProfile = incomingGlobal;
      if (incomingGlobal.isNotEmpty) touched++;
    } else if (incomingGlobal.isNotEmpty) {
      globalProfile = _mergeText(globalProfile, incomingGlobal, maxGlobalChars);
      touched++;
    }

    if (j['roleNotes'] is Map) {
      for (final e in (j['roleNotes'] as Map).entries) {
        final id = '${e.key}'.trim();
        final text = _clip('${e.value ?? ''}', maxRoleChars);
        if (id.isEmpty || text.isEmpty) continue;
        roleNotes[id] = overwrite
            ? text
            : _mergeText(roleNotes[id] ?? '', text, maxRoleChars);
        touched++;
      }
    }

    if (j['monologues'] is Map) {
      for (final e in (j['monologues'] as Map).entries) {
        final id = '${e.key}'.trim();
        final text = _clip('${e.value ?? ''}', maxMonologueChars);
        if (id.isEmpty || text.isEmpty) continue;
        if (overwrite || (monologues[id] ?? '').isEmpty) {
          monologues[id] = text;
          touched++;
        }
      }
    }

    if (j['cursors'] is Map) {
      for (final e in (j['cursors'] as Map).entries) {
        final id = '${e.key}'.trim();
        final cur = '${e.value ?? ''}'.trim();
        if (id.isEmpty || cur.isEmpty) continue;
        if (overwrite || !cursors.containsKey(id)) cursors[id] = cur;
      }
    }

    if (j['updatedAt'] is Map) {
      for (final e in (j['updatedAt'] as Map).entries) {
        final id = '${e.key}'.trim();
        final ts = (e.value as num?)?.toInt() ?? 0;
        if (id.isEmpty || ts <= 0) continue;
        if (overwrite || (updatedAt[id] ?? 0) < ts) updatedAt[id] = ts;
      }
    }

    return touched;
  }

  /// Seamless one-way conversion from legacy `MemoryItem` list exports/prefs.
  int _importLegacyList(List<dynamic> list, {required bool overwrite}) {
    if (overwrite) clearAll();
    final globalLines = <String>[];
    final byChat = <String, List<String>>{};
    var imported = 0;
    for (final raw in list) {
      if (raw is! Map) continue;
      if (raw['forgotten'] == true || raw['done'] == true) continue;
      final content = '${raw['content'] ?? ''}'.trim();
      if (content.isEmpty) continue;
      final chatId =
          raw['chatId'] is String ? (raw['chatId'] as String).trim() : '';
      final bullet = '- $content';
      if (chatId.isEmpty) {
        if (!globalLines.contains(bullet)) {
          globalLines.add(bullet);
          imported++;
        }
      } else {
        final bucket = byChat.putIfAbsent(chatId, () => []);
        if (!bucket.contains(bullet)) {
          bucket.add(bullet);
          imported++;
        }
      }
    }
    if (globalLines.isNotEmpty) {
      globalProfile = _mergeText(
        globalProfile,
        globalLines.join('\n'),
        maxGlobalChars,
      );
    }
    for (final e in byChat.entries) {
      roleNotes[e.key] = _mergeText(
        roleNotes[e.key] ?? '',
        e.value.join('\n'),
        maxRoleChars,
      );
    }
    return imported;
  }

  static String _mergeText(String existing, String incoming, int cap) {
    final a = existing.trim();
    final b = incoming.trim();
    if (a.isEmpty) return _clip(b, cap);
    if (b.isEmpty || a.contains(b)) return _clip(a, cap);
    if (b.contains(a)) return _clip(b, cap);
    return _clip('$a\n$b', cap);
  }

  static String _clip(String raw, int cap) {
    final t = raw.trim();
    if (t.length <= cap) return t;
    return t.substring(0, cap).trimRight();
  }
}

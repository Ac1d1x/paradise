part of 'store.dart';

/// Snapshots Store state, applies decoded backup sections, and schedules writes.
extension BackupStore on Store {
  // ---------------------------------------------------------- auto backup

  void _loadAutoBackup() {
    final sp = _sp;
    autoBackup
      ..mode = sp.getString('autoBackup.mode') ?? 'change'
      ..intervalMin = sp.getInt('autoBackup.intervalMin') ?? 720
      ..windowStart = sp.getInt('autoBackup.windowStart') ?? 180
      ..windowEnd = sp.getInt('autoBackup.windowEnd') ?? 300
      ..lastAt = sp.getInt('autoBackup.lastAt') ?? 0;
  }

  /// HumanHub already persists these sections before notifying. A heartbeat
  /// with no actual changes must not make change-mode backups due again.
  void _watchHumanForBackup() {
    (Object?, Object?, Object?, Object?, Object?) state() => (
          _sp.get('h_settings'),
          _sp.get('h_stickers'),
          _sp.get('h_memory'),
          _sp.get('h_wallet'),
          _sp.get('h_tasks'),
        );
    var previous = state();
    human?.addListener(() {
      final next = state();
      if (next == previous) return;
      previous = next;
      _markBackupDirty();
    });
  }

  /// Persists the policy; turning a mode on kicks an immediate write so the
  /// switch never sits on an empty promise.
  Future<void> setAutoBackup(
      {String? mode,
      int? intervalMin,
      int? windowStart,
      int? windowEnd}) async {
    final ab = autoBackup;
    if (mode != null) ab.mode = mode;
    if (intervalMin != null) ab.intervalMin = intervalMin;
    if (windowStart != null) ab.windowStart = windowStart;
    if (windowEnd != null) ab.windowEnd = windowEnd;
    final sp = _sp;
    await sp.setString('autoBackup.mode', ab.mode);
    await sp.setInt('autoBackup.intervalMin', ab.intervalMin);
    await sp.setInt('autoBackup.windowStart', ab.windowStart);
    await sp.setInt('autoBackup.windowEnd', ab.windowEnd);
    if (ab.enabled) await backupNow();
    bump(dataChanged: false);
  }

  /// This revision only makes sense within one Store's lifetime. On load the
  /// first snapshot is eligible after the gap, even after an unclean exit.
  int _backupFingerprint() => _dataVersion;

  /// Cadence of the full snapshot, independent of the curated archive's
  /// schedule: the zip is a directory-sized artifact, so it runs once a day
  /// at most and never twice in a row from one editing burst.
  static const _fullBackupGapMs = 24 * 60 * 60 * 1000;

  Future<void> _autoBackupTick({DateTime? at, bool force = false}) async {
    if (_backupJob != null || (!force && !onboarded)) return;
    final ab = autoBackup;
    final sink = _backupSink;
    if (sink == null) return;
    final now = at ?? DateTime.now();
    final fp = _backupFingerprint();
    final changed = _backupDirty || fp != ab.lastHash;
    if (!force && !ab.shouldRun(now, dataChanged: changed)) return;
    final job = _writeBackups(sink, now, fp, fullSnapshot: force);
    _backupJob = job;
    try {
      await job;
    } finally {
      _backupJob = null;
    }
  }

  Future<void> _writeBackups(BackupSink sink, DateTime now, int fingerprint,
      {required bool fullSnapshot}) async {
    final Uint8List bytes;
    try {
      bytes = await exportBackupArchive();
      await sink.write(bytes);
      autoBackup.noteSuccess(now, fingerprint);
      _backupDirty = false;
      await _sp.setInt('autoBackup.lastAt', autoBackup.lastAt);
    } catch (_) {
      _backupDirty = true;
      return;
    }
    bump(dataChanged: false);
    unawaited(_uploadRemote(bytes));
    await _writeFullBackup(force: fullSnapshot);
  }

  /// Forces a write immediately, whatever the schedule says.
  Future<void> backupNow() => _autoBackupTick(force: true);

  @visibleForTesting
  Future<void> debugAutoBackupTick(DateTime now) => _autoBackupTick(at: now);

  /// The backup an onboarding restore can offer. Null when none exists.
  Future<Uint8List?> readAutoBackup() async {
    final sink = _backupSink;
    if (sink == null) return null;
    try {
      final raw = await sink.read();
      if (raw == null || raw.isEmpty) return null;
      return raw is Uint8List ? raw : Uint8List.fromList(raw);
    } catch (_) {
      return null;
    }
  }

  /// Rebuilds the whole data directory snapshot and overwrites the shared
  /// copy. Runs right after the archive write inside the same guard so the
  /// two artifacts can never disagree about which schedule they follow.
  ///
  /// The build itself runs in a worker isolate and streams to a temp file:
  /// on the main isolate it is a several-second freeze (the whole data
  /// directory, zipped, with every file read into the heap on the way),
  /// which is exactly the input-dispatch-timeout ANR a 15 second heartbeat
  /// lands on while the user is mid-scroll. The path crosses the channel,
  /// not the bytes: Binder caps one transaction near a megabyte and the
  /// snapshot is routinely larger.
  ///
  /// [force] skips the daily cadence: the user pressing "backup now" asked
  /// for both artifacts with their own hand. The heartbeat passes false.
  Future<void> _writeFullBackup({bool force = false}) async {
    final sink = _debugFullSink ?? _fullSink;
    if (sink == null) return;
    if (_fullBackupRunning) return;
    // The curated archive follows the user's 45s/interval/window schedule;
    // this one is a directory-sized artifact and must not: every keystroke
    // flush would re-zip everything, and its own walk used to fold the
    // previous zip into the next one.
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        now - (_sp.getInt('autoBackup.fullAt') ?? 0) < _fullBackupGapMs) return;
    _fullBackupRunning = true;
    File? zip;
    try {
      final prefs = <String, Object?>{
        for (final k in _sp.getKeys()) k: _sp.get(k)
      };
      zip = await compute(
          runFullBackupJob,
          FullBackupJob(
            docsPath: (_debugBackupDocsDir ??
                    await getApplicationDocumentsDirectory())
                .path,
            dbDirPath: await FullBackup.dbDirPath(),
            tmpPath: (await getTemporaryDirectory()).path,
            prefs: prefs,
          ));
      if (zip == null) return;
      await sink.writeFile(zip);
      await _sp.setInt('autoBackup.fullAt', now);
    } catch (_) {
      // A failed snapshot must never fail the curated archive's
      // bookkeeping, and never marks the store dirty again either.
    } finally {
      _fullBackupRunning = false;
      if (zip != null) {
        try {
          if (await zip.exists()) await zip.delete();
        } catch (_) {}
      }
    }
  }

  /// The full zip backup a reinstall can offer. Null when none exists.
  Future<Uint8List?> readFullBackup() async {
    final sink = _fullSink;
    if (sink == null) return null;
    try {
      final raw = await sink.read();
      return raw == null || raw.isEmpty ? null : raw;
    } catch (_) {
      return null;
    }
  }

  /// Whether a full zip backup file exists at all, readable or not.
  Future<bool> hasFullBackupFile() async {
    final sink = _fullSink;
    if (sink == null) return false;
    try {
      return await sink.exists();
    } catch (_) {
      return false;
    }
  }

  /// Whether a backup file exists at all, even one this fresh install cannot
  /// read directly. Drives the manual-pick offer in onboarding.
  Future<bool> hasAutoBackupFile() async {
    final sink = _backupSink;
    if (sink == null) return false;
    try {
      return await sink.exists();
    } catch (_) {
      return false;
    }
  }

  /// Test seam: point the auto backup at a directory sink so a tick can be
  /// verified end to end without the MediaStore channel.
  @visibleForTesting
  set debugBackupSink(BackupSink? sink) => _backupSink = sink;

  /// Test seam for the full zip backup, same idea as [debugBackupSink].
  @visibleForTesting
  set debugFullBackupSink(FullBackupSink? sink) => _debugFullSink = sink;

  // ----------------------------------------------------------------- archive

  /// The archive shared by manual, automatic, WebDAV and S3 exports.
  /// Existing JSON and backup.json ZIP archives remain readable on import.
  Future<Uint8List> exportBackupArchive() {
    final hub = human;
    final document = BackupDoc(
      version: backupArchiveVersion,
      appVersion: appVersion,
      exportedAt: DateTime.now(),
      chats: [for (final chat in chats) chat.toJson()],
      personas: [for (final persona in personas) persona.toJson()],
      settings: exportSettings(),
      ai: _ai?.settings.toJson(),
      human: hub?.settings.toJson(),
      tasks: hub?.scheduler.toJson(),
      wallet: hub?.wallet.toJson(),
      speech: _speech?.toJson(),
      stickers: hub == null
          ? null
          : _backupItems('lib3.stickers', hub.stickers.toJson()),
      memory:
          hub == null ? null : _backupItems('lib3.memory', hub.memory.toJson()),
    );
    return compute(_buildStoreBackupArchive, document);
  }

  @visibleForTesting
  set debugBackupDocsDir(Directory? dir) => _debugBackupDocsDir = dir;

  @visibleForTesting
  Directory? get debugBackupDocsDir => _debugBackupDocsDir;

  /// Restores an archive, or an old plain-json backup.
  ///
  /// The assets are unpacked into app storage first, then every path in the
  /// document that pointed at one of them is rewritten to its new home before
  /// the document is applied. Doing it in that order is what makes avatars,
  /// stickers and the wallpaper come back on a device that never had the files.
  Future<BackupReport> importBackupArchive(List<int> bytes,
      {required bool overwrite}) async {
    final archive = await compute(parseJsonBackupArchive, bytes);
    final report = BackupReport()
      ..warnings.addAll(archive.warnings)
      ..warnings.addAll(
          archive.missing.map((path) => 'file $path was missing at export'));
    final moved = await _restoreAssets(archive.assets, report);
    final doc = archive.document;
    if (moved.isNotEmpty || doc.version == backupArchiveVersion) {
      final missing = <String>{};
      for (final (:map, :key, :path) in _visitAssetFields(doc)) {
        if (moved[path] case final destination?) {
          map[key] = destination;
        } else if (doc.version == backupArchiveVersion &&
            path.startsWith('files/')) {
          if (missing.add(path))
            report.warnings.add('file $path, missing from the archive');
          map[key] = '';
        }
      }
    }
    return _applyBackupDoc(doc, report, overwrite: overwrite);
  }

  /// Writes every carried file into a fresh directory under app storage and
  /// returns a map from the exporting device's path to the new one.
  Future<Map<String, String>> _restoreAssets(
      Map<String, Uint8List> assets, BackupReport report) async {
    final moved = <String, String>{};
    if (assets.isEmpty) return moved;
    final Directory dir;
    try {
      final base =
          _debugBackupDocsDir ?? await getApplicationDocumentsDirectory();
      final root = Directory(p.join(base.path, 'restored_assets'));
      if (await FileSystemEntity.type(root.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const FileSystemException('Unsafe restored assets directory.');
      }
      await root.create(recursive: true);
      dir = await root.createTemp('backup-');
    } catch (_) {
      report.warnings.add('the backup files, could not be restored');
      return moved;
    }
    var index = 0;
    for (final entry in assets.entries) {
      try {
        final name = '${index++}_${safeBackupAssetName(entry.key)}';
        final file = File(p.join(dir.path, name));
        await file.writeAsBytes(entry.value, flush: true);
        moved[entry.key] = file.path;
        report.files++;
      } on FileSystemException {
        report.warnings.add('file ${entry.key}, could not be restored');
      }
    }
    return moved;
  }

  // ------------------------------------------------------------------ remote

  void _loadRemoteBackup() {
    final raw = _sp.getString('backup.remote');
    if (raw == null || raw.isEmpty) return;
    try {
      remoteBackup =
          RemoteConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // a damaged blob reads as unset; never let it stop the app
    }
  }

  /// Persists a remote target. Kept out of the exported document on purpose:
  /// the archive is a thing people hand around, and this holds credentials.
  Future<void> setRemoteBackup(RemoteConfig config) async {
    remoteBackup = config;
    await _sp.setString('backup.remote', jsonEncode(config.toJson()));
    bump(dataChanged: false);
  }

  /// Probes the configured target. Never throws: the answer is the message.
  Future<RemoteResult> testRemoteBackup() async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) return const RemoteResult(false, 'Not configured.');
    try {
      return await cfg.build().test();
    } catch (e) {
      return RemoteResult(false, '$e');
    }
  }

  /// Uploads the current archive right now. Throws so the UI can report a
  /// failure the user just asked for.
  Future<void> backupToRemoteNow() async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) throw StateError('Remote backup is not configured.');
    final at = DateTime.now();
    await cfg
        .build()
        .upload(await exportBackupArchive(), remoteBackupFileName(at));
    await _sp.setString('backup.remoteDate', _remoteDay(at));
  }

  /// The archives already on the remote, newest first. Only names this app
  /// understands are returned, so a folder shared with other files stays clean.
  Future<List<RemoteEntry>> listRemoteBackups() async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) return const [];
    final entries = await cfg.build().list();
    return (entries
        .where((e) =>
            e.name.endsWith('.$autoBackupExt') || e.name.endsWith('.json'))
        .toList()
      ..sort((a, b) => b.name.compareTo(a.name)));
  }

  /// Downloads one remote archive and restores it. [name] comes from
  /// [listRemoteBackups].
  Future<BackupReport> restoreFromRemote(String name,
      {required bool overwrite}) async {
    final cfg = remoteBackup;
    if (!cfg.isConfigured) throw StateError('Remote backup is not configured.');
    final bytes = await cfg.build().download(name);
    return importBackupArchive(bytes, overwrite: overwrite);
  }

  /// The automatic remote copy: at most once a day, named by that day.
  ///
  /// The local sink runs after every editing burst; the remote must not, or a
  /// few minutes of typing would push a dozen near-identical uploads. One dated
  /// file per day keeps the folder readable and the traffic bounded, and a run
  /// later the same day finds the marker set and does nothing.
  Future<void> _uploadRemote(List<int> bytes) async {
    final cfg = remoteBackup;
    if (!cfg.enabled || !cfg.isConfigured) return;
    final at = DateTime.now();
    final day = _remoteDay(at);
    if ((_sp.getString('backup.remoteDate') ?? '') == day) return;
    try {
      // Keep PR #15's once-per-day remote snapshots. Only the local automatic
      // backup overwrites the previous file on every change.
      await cfg.build().upload(
          bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
          remoteBackupFileName(at));
      await _sp.setString('backup.remoteDate', day);
      bump(dataChanged: false);
    } catch (_) {
      // remote is best effort; the local copy already succeeded, and a failure
      // leaves the date unset so the next tick tries again the same day
    }
  }

  static String _remoteDay(DateTime at) {
    String p(int v) => v.toString().padLeft(2, '0');
    return '${at.year}-${p(at.month)}-${p(at.day)}';
  }

  /// The document to hand the user. Carries the provider keys in `secrets`:
  /// a backup whose restore leaves every provider unconfigured is no backup.
  String exportBackupString() => buildBackup(
        chats: chats.map((c) => c.toJson()).toList(),
        personas: personas.map((p) => p.toJson()).toList(),
        stickers: human == null
            ? null
            : _backupItems('lib3.stickers', human!.stickers.toJson()),
        memory: human == null
            ? null
            : _backupItems('lib3.memory', human!.memory.toJson()),
        wallet: human?.wallet.toJson(),
        // MCP headers may contain bearer tokens. Keep those on this device.
        humanSettings: human == null
            ? null
            : {...human!.settings.toJson(), 'mcp': <Object>[]},
        tasks: human?.scheduler.toJson(),
        settings: exportSettings(),
        ai: _ai?.settings.toJson(),
        secrets: {
          for (final provider in _ai?.settings.providers ?? const <Provider>[])
            if (_ai!.usableKeys(provider.id).firstOrNull case final key?) provider.id: key.secret,
        },
        secretPool: {
          for (final provider in _ai?.settings.providers ?? const <Provider>[])
            if (_ai!.keysOf(provider.id).length > 1)
              provider.id: _ai!.keysOf(provider.id).map((entry) => entry.toJson(includeId: false)).toList(),
        },
      );

  /// The preferences worth carrying to another phone.
  ///
  /// Not a dump of SharedPreferences: that would carry the API keys and the
  /// per chat compaction checkpoints, and a user who reads the file should not
  /// be holding credentials.
  Map<String, dynamic> exportSettings() => {
        'dark': dark,
        'textSize': textSize,
        'bubbleRadius': bubbleRadius,
        'haptics': haptics,
        'countMuted': countMuted,
        'showThinking': showThinking,
        'agentMode': agentMode,
        'agentMaxPass': agentMaxPass,
        'userBio': userBio,
        'locale': localeTag,
        'wallpaperPath': wallpaperPath,
        'wallpaperBlur': wallpaperBlur,
        'wallpaperBubbleGrad': wallpaperBubbleGrad,
        'wallpaperColor': wallpaperColor,
      };

  /// Applies a file.
  ///
  /// Every section is independent and every record is applied on its own, so one
  /// unreadable conversation cannot cost the rest of the backup. That is the
  /// failure this whole change exists to remove: the loader this replaces
  /// wrapped the entire chat list in one try and cleared it on any error.
  BackupReport importBackupString(String raw, {required bool overwrite}) =>
      _applyBackupDoc(parseBackup(raw), BackupReport(), overwrite: overwrite);

  BackupReport _applyBackupDoc(BackupDoc doc, BackupReport report,
      {required bool overwrite}) {
    final picked =
        selectChats(doc, chats.map((c) => c.id), overwrite: overwrite);
    report.warnings.addAll(picked.skipped);
    for (final j in picked.take) {
      try {
        final c = Chat.fromJson(j);
        final at = chats.indexWhere((e) => e.id == c.id);
        if (at >= 0) {
          // the old one keeps its listener, the replacement needs its own or
          // later edits to it would never be saved
          _unlisten(chats[at]);
          chats[at] = c;
        } else {
          chats.add(c);
        }
        // createChat does the same, and a chat without it changes without ever
        // reaching storage
        _listen(c);
        report.chats++;
        report.messages += c.msgs.length;
      } catch (e) {
        report.warnings.add('chat ${j['id']}, could not be read');
      }
    }

    for (final j in doc.personas) {
      try {
        final p = UserPersona.fromJson(j);
        if (p.id.isEmpty) continue;
        final at = personas.indexWhere((e) => e.id == p.id);
        if (at >= 0 && !overwrite) continue;
        if (at >= 0) {
          personas[at] = p;
        } else {
          personas.add(p);
        }
        report.personas++;
      } catch (_) {
        report.warnings.add('a persona card, could not be read');
      }
    }
    if (report.personas > 0) _savePersonas();

    final h = human;
    if (h != null) {
      report.stickers = _restoreItems(doc.stickers, 'lib3.stickers',
          h.stickers.items, (item) => item.id, UserSticker.fromJson, report,
          overwrite: overwrite);
      report.memories = _restoreItems(doc.memory, 'lib3.memory', h.memory.items,
          (item) => item.id, MemoryItem.fromJson, report,
          overwrite: overwrite);
      // Wallet, assistant settings and scheduled messages use their own
      // loaders. MCP headers may hold credentials, so retain this device's
      // MCP entries rather than importing secrets from a shared backup.
      var humanTouched = doc.stickers != null || doc.memory != null;
      if (doc.wallet != null) {
        try {
          h.wallet.loadJson(doc.wallet!);
          report.wallet = true;
          humanTouched = true;
        } catch (_) {
          report.warnings.add('the wallet, could not be read');
        }
      }
      if (doc.human != null) {
        try {
          h.settings = HumanSettings.fromJson(
              {...doc.human!, 'mcp': h.settings.toJson()['mcp']});
          report.human = true;
          humanTouched = true;
        } catch (_) {
          report.warnings.add('the assistant settings, could not be read');
        }
      }
      if (doc.tasks != null) {
        try {
          h.scheduler.loadJson(doc.tasks!);
          report.tasks = doc.tasks!.length;
          humanTouched = true;
        } catch (_) {
          report.warnings.add('the scheduled messages, could not be read');
        }
      }
      if (humanTouched) h.changed();
    }

    report.settings = _applySettings(doc.settings);
    _restoreSpeech(doc.speech, report);

    final ai = _ai;
    if (ai != null && doc.ai != null) {
      try {
        // providers and the chain come back together with the secrets below,
        // so a restored provider is working, not just present
        ai.update((_) => sanitizeAiSettings(doc.ai!));
        report.ai = true;
      } catch (_) {
        report.warnings.add('the model configuration, could not be read');
      }
    }
    final secrets = doc.secrets ?? const <String, dynamic>{};
    final pools = doc.secretPool ?? const <String, dynamic>{};
    for (final providerId in {...secrets.keys, ...pools.keys}) {
      if (ai?.restoreKeyPool(providerId, pools[providerId]) ?? false) {
        report.secrets++;
        continue;
      }
      final value = secrets[providerId];
      if (value is String && value.trim().isNotEmpty) {
        ai?.restoreKeyPool(providerId, [{'secret': value, 'label': '\u9ed8\u8ba4'}]);
        report.secrets++;
      }
    }

    chatsChanged();
    return report;
  }

  void _restoreSpeech(Map<String, dynamic>? speech, BackupReport report) {
    final voice = _speech;
    if (voice == null || speech == null) return;
    try {
      if (speech['engine'] case final String value)
        voice.setEngine(ttsEngineOf(value));
      if (speech['baseUrl'] case final String value) voice.setBaseUrl(value);
      if (speech['model'] case final String value) voice.setModel(value);
      if (speech['voice'] case final String value) voice.setVoice(value);
      if (speech['instructions'] case final String value)
        voice.setInstructions(value);
      if (speech['speed'] case final num value)
        voice.setSpeed(value.toDouble());
      if (speech['authStyle'] case final String value)
        voice.setAuthStyle(authStyleOf(value));
    } catch (_) {
      report.warnings.add('voice settings could not be restored');
    }
  }

  int _applySettings(Map<String, dynamic> s) {
    var n = 0;
    void put<T>(String key, T value, void Function(T) apply) {
      final v = s[key];
      if (v is T) {
        apply(v);
        n++;
      }
    }

    put('dark', dark, setDark);
    put('textSize', textSize, setTextSize);
    put('bubbleRadius', bubbleRadius, setRadius);
    put('haptics', haptics, setHaptics);
    put('countMuted', countMuted, setCountMuted);
    put('showThinking', showThinking, setShowThinking);
    put('agentMode', agentMode, setAgentMode);
    put('agentMaxPass', agentMaxPass, setAgentMaxPass);
    put('userBio', userBio, (v) => setProfile(bio: v));
    final locale = s['locale'];
    if (locale is String || (s.containsKey('locale') && locale == null)) {
      setLocale(locale is String && locale.isNotEmpty ? locale : null);
      n++;
    }
    put('wallpaperPath', wallpaperPath, setWallpaper);
    put('wallpaperBlur', wallpaperBlur, setWallpaperBlur);
    put('wallpaperBubbleGrad', wallpaperBubbleGrad, setWallpaperBubbleGrad);
    final wc = s['wallpaperColor'];
    if (wc is int || (s.containsKey('wallpaperColor') && wc == null)) {
      setWallpaperColor(wc is int && wc != 0 ? wc : null);
      n++;
    }
    return n;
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

/// Yields only known asset fields; a caption or prompt that happens to match a
/// file path must never be rewritten. Old messages can carry a flat `path`.
Iterable<({Map map, String key, String path})> _visitAssetFields(
    BackupDoc doc) sync* {
  Iterable<({Map map, String key, String path})> fields(
      Object? map, List<String> keys) sync* {
    if (map is! Map) return;
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.isNotEmpty)
        yield (map: map, key: key, path: value);
    }
  }

  yield* fields(doc.settings, const ['wallpaperPath']);
  for (final chat in doc.chats) {
    yield* fields(chat, const ['wallpaperPath']);
    yield* fields(chat['persona'], const ['avatarPath']);
    if (chat['msgs'] case final List messages) {
      for (final message in messages.whereType<Map>()) {
        yield* fields(message['data'], const ['path', 'thumb']);
        if (doc.version == backupVersion)
          yield* fields(message, const ['path']);
      }
    }
  }
  for (final persona in doc.personas) {
    yield* fields(persona, const ['avatarPath']);
  }
  if (doc.stickers?['items'] case final List stickers) {
    for (final sticker in stickers.whereType<Map>()) {
      if (sticker['kind'] != 'emoji')
        yield* fields(sticker, const ['value', 'thumb']);
    }
  }
}

/// Runs in a worker: rewriting the copied maps cannot mutate the live Store.
Future<Uint8List> _buildStoreBackupArchive(BackupDoc document) async {
  final assets = <String, BackupArchiveAsset>{};
  final locations = <String, String>{};
  final missing = <String>[];
  var remaining = backupAssetBudget;
  for (final (:map, :key, :path) in _visitAssetFields(document)) {
    if (!p.posix.isAbsolute(path) && !p.windows.isAbsolute(path)) continue;
    if (!locations.containsKey(path)) {
      final bytes = await _readBackupAsset(path, remaining);
      if (bytes == null) {
        missing.add(path);
        locations[path] = path;
      } else {
        final asset = BackupArchiveAsset(name: path, bytes: bytes);
        final existing = assets[asset.path];
        if (existing == null) {
          assets[asset.path] = asset;
          remaining -= bytes.length;
        } else if (existing.sha != asset.sha) {
          throw StateError(
              'Two files have the same backup asset path: ${asset.path}');
        }
        locations[path] = asset.path;
      }
    }
    map[key] = locations[path]!;
  }
  return buildJsonBackupArchive(
      document: document, assets: assets.values, missing: missing);
}

Future<Uint8List?> _readBackupAsset(String path, int remaining) async {
  if (remaining <= 0) return null;
  try {
    final file = await File(path).open();
    try {
      final size = await file.length();
      if (size <= 0 || size > remaining) return null;
      final data = await file.read(size + 1);
      return data.length == size ? data : null;
    } finally {
      await file.close();
    }
  } on FileSystemException {
    return null;
  } on ArgumentError {
    return null;
  }
}

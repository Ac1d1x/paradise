import 'preference_load.dart';
import 'backup/backup.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/x.dart';
import 'ai/compaction_types.dart';
import 'ai/conversation_model.dart' show ModelRef;
import 'ai/gateway.dart';
import 'ai/registry.dart';
import 'ai/request_log.dart';
import 'ai/schema.dart';

const _settingsKey = 'ai.gateway.v1';
const _keyPrefix = 'ai.keys.v1.';
const _compactionPrefix = 'ai.compaction.';

/// Owns modern AI gateway configuration: providers, multi-key pools,
/// weighted model pool, retry/timeout settings, and per-chat compaction checkpoints.
class AiConfig extends ChangeNotifier with PreferenceLoad {
  AiConfig._(this._sp);

  final SharedPreferences _sp;

  AiGatewaySettings _settings = defaultGatewaySettings();
  final Map<String, List<ApiKeyEntry>> _keys = {};
  final Map<String, Compaction> _compactions = {};
  late final RequestLog requestLog = RequestLog(secrets: () => allSecrets);
  late final AiGateway gateway = AiGateway(this);
  int _seq = 0;

  bool _storedSettings = false;
  bool get hasStoredSettings => _storedSettings;

  AiGatewaySettings get settings => _settings;
  Map<String, Compaction> get compactions => Map.unmodifiable(_compactions);

  List<ApiKeyEntry> keysOf(String providerId) =>
      List.unmodifiable(_keys[providerId] ?? const <ApiKeyEntry>[]);

  List<ApiKeyEntry> usableKeys(String providerId) => [
        for (final k in _keys[providerId] ?? const <ApiKeyEntry>[])
          if (k.enabled && k.secret.trim().isNotEmpty) k,
      ];

  bool hasUsableKey(String providerId) => usableKeys(providerId).isNotEmpty;

  String keyOf(String providerId) =>
      usableKeys(providerId).firstOrNull?.secret ?? '';

  Iterable<String> get allSecrets =>
      _keys.values.expand((pool) => pool.map((e) => e.secret));

  bool get ready => poolReady(_settings) && _hasRunnablePoolEntry();

  bool _hasRunnablePoolEntry() {
    for (final e in activePool(_settings)) {
      if (hasUsableKey(e.providerId)) return true;
    }
    return false;
  }

  bool hasAnyKey() => _settings.providers.any((p) => hasUsableKey(p.id));

  Provider? providerOf(String providerId) =>
      findProvider(_settings, providerId);

  bool get relayEnabled =>
      hasUsableKey(relayProviderId) &&
      providerOf(relayProviderId)?.enabled == true;

  String get poolSummary {
    final entries = activePool(_settings);
    if (entries.isEmpty) {
      return hasAnyKey()
          ? L10n.current.aiSummaryNoNodes
          : L10n.current.aiSummaryNoKey;
    }
    final total = entries.fold<int>(0, (s, e) => s + e.weight);
    return entries.map((e) {
      final p = findProvider(_settings, e.providerId);
      final pct = total > 0 ? (e.weight * 100 / total).round() : 0;
      return '${p?.name ?? e.providerId} · ${e.modelId} ($pct%)';
    }).join('  |  ');
  }

  Map<String, dynamic> exportBackup() => settings.toJson();
  Map<String, dynamic>? exportSecrets() {
    final pools = <String, dynamic>{};
    for (final provider in settings.providers) {
      final keys = keysOf(provider.id);
      if (keys.isNotEmpty) {
        pools[provider.id] =
            keys.map((key) => key.toJson(includeId: false)).toList();
      }
    }
    return pools.isEmpty ? null : pools;
  }

  void importBackup(BackupDoc doc, BackupReport report,
      {required bool overwrite}) {
    final ai = this;
    final aiInitialized = (ai.hasStoredSettings || ai.hasAnyKey());
    final mergeAi = !overwrite && aiInitialized;
    final addedProviders = <String>{};
    if (doc.ai != null) {
      try {
        final restored = AiGatewaySettings.fromJson(doc.ai!);
        if (!mergeAi) {
          ai.update((_) => restored);
          report.ai = true;
        } else {
          final providerIds = ai.settings.providers.map((p) => p.id).toSet();
          final providers = <Provider>[];
          for (final provider in restored.providers) {
            if (providerIds.add(provider.id)) providers.add(provider);
          }
          if (providers.isNotEmpty) {
            ai.update((settings) => settings.copyWith(
                  providers: [...settings.providers, ...providers],
                ));
            report.ai = true;
          }
          addedProviders.addAll(providers.map((p) => p.id));
        }
      } catch (_) {
        report.warnings.add('the model configuration, could not be read');
      }
    }
    final pools = doc.secretPool ?? const <String, dynamic>{};
    if (pools.isNotEmpty) {
      for (final entry in pools.entries) {
        final providerId = entry.key;
        final canRestore = !mergeAi ||
            addedProviders.contains(providerId) ||
            ai.keysOf(providerId).isEmpty;
        if (!canRestore) continue;
        if (ai.restoreKeyPool(providerId, entry.value)) {
          report.secrets++;
        }
      }
    }
  }

  static Future<AiConfig> load() async {
    final sp = await SharedPreferences.getInstance();
    final c = AiConfig._(sp);

    AiRegistryCache.reader = () => c.readPref<String>(sp, 'ai.catalog');
    AiRegistryCache.writer = (v) => sp.setString('ai.catalog', v);
    restoreCatalog();

    final raw = c.readPref<String>(sp, _settingsKey);
    if (raw != null) {
      try {
        c._settings =
            AiGatewaySettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        c._storedSettings = true;
      } catch (_) {
        c.loadReliable = false;
        c._settings = defaultGatewaySettings();
      }
      if (c.loadReliable && c._ensureRelay()) c._save().ignore();
    } else {
      c._settings = defaultGatewaySettings();
    }

    for (final p in c._settings.providers) {
      c._loadKeys(p.id);
    }
    c._loadCompactions();
    return c;
  }

  bool _ensureRelay() {
    if (_settings.providers.any((p) => p.id == relayProviderId)) return false;
    _settings = _settings.copyWith(
      providers: [buildRelayProvider(), ..._settings.providers],
    );
    return true;
  }

  void _loadKeys(String providerId) {
    final raw = readPref<String>(_sp, '$_keyPrefix$providerId');
    if (raw == null) return;
    try {
      final list = jsonDecode(raw);
      if (list is! List) throw const FormatException('Invalid key list');
      final entries = _parseKeyList(list, keepIds: true);
      if (entries.isNotEmpty) _keys[providerId] = entries;
    } catch (_) {
      loadReliable = false;
    }
  }

  List<ApiKeyEntry> _parseKeyList(List<dynamic> raw, {required bool keepIds}) {
    final out = <ApiKeyEntry>[];
    final used = <String>{};
    for (final item in raw) {
      final entry = ApiKeyEntry.fromJson(
        item,
        fallbackId: _newId('key'),
        keepId: keepIds,
      );
      if (entry != null && used.add(entry.id)) out.add(entry);
    }
    return out;
  }

  void _loadCompactions() {
    for (final key in _sp.getKeys()) {
      if (!key.startsWith(_compactionPrefix)) continue;
      try {
        final j =
            jsonDecode(readPref<String>(_sp, key)!) as Map<String, dynamic>;
        _compactions[key.substring(_compactionPrefix.length)] =
            Compaction.fromJson(j);
      } catch (_) {
        loadReliable = false;
      }
    }
  }

  Future<bool> _save() {
    _storedSettings = true;
    return _sp.setString(_settingsKey, jsonEncode(_settings.toJson()));
  }

  void _cleanupRemovedProviders(Iterable<String> oldIds) {
    final live = _settings.providers.map((p) => p.id).toSet();
    for (final id in {...oldIds, ..._keys.keys}) {
      if (!live.contains(id)) {
        _keys.remove(id);
        _sp.remove('$_keyPrefix$id');
      }
    }
  }

  void update(AiGatewaySettings Function(AiGatewaySettings) patch) {
    final oldIds = _settings.providers.map((p) => p.id).toList();
    _settings = patch(_settings);
    _cleanupRemovedProviders(oldIds);
    gateway.router.prune(_settings);
    _save();
    notifyListeners();
  }

  // ------------------------------------------------------------- provider CRUD

  String newId(String prefix) => _newId(prefix);

  String _newId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  void addProvider(Provider provider) => update(
        (s) => s.copyWith(providers: [...s.providers, provider]),
      );

  void upsertProvider(Provider provider) => update((s) {
        final exists = s.providers.any((p) => p.id == provider.id);
        return s.copyWith(
          providers: exists
              ? [
                  for (final p in s.providers)
                    p.id == provider.id ? provider : p
                ]
              : [...s.providers, provider],
        );
      });

  void configurePrimary({String? base, String? key, String? mdl}) {
    final provider = settings.providers.firstOrNull;
    if (provider == null) return;
    if (base != null) {
      final url = base.trim().isEmpty ? 'https://api.openai.com/v1' : base.trim();
      patchProvider(provider.id, (p) => p.copyWith(baseUrl: url));
    }
    if (key != null) saveApiKey(provider.id, key);
    if (mdl != null) {
      final id = mdl.trim().isEmpty ? 'gpt-4o-mini' : mdl.trim();
      for (final e in settings.pool.where((e) => e.providerId == provider.id).toList()) {
        removePoolEntry(e.id);
      }
      addPoolEntry(provider.id, id);
    }
  }

  void patchProvider(String providerId, Provider Function(Provider) patch) =>
      update((s) => s.copyWith(
            providers: [
              for (final p in s.providers) p.id == providerId ? patch(p) : p,
            ],
          ));

  void cloneProvider(String providerId) {
    final src = providerOf(providerId);
    if (src == null) return;
    final id = _newId('prov');
    addProvider(src.copyWith(
      id: id,
      name: '${src.name} (Copy)',
      builtIn: false,
      relay: false,
    ));
  }

  void removeProvider(String providerId) => update((s) => s.copyWith(
        providers: s.providers.where((p) => p.id != providerId).toList(),
        pool: s.pool.where((e) => e.providerId != providerId).toList(),
      ));

  void upsertModel(String providerId, ModelEntry model) =>
      patchProvider(providerId, (p) {
        final exists = p.models.any((m) => m.id == model.id);
        return p.copyWith(
          models: exists
              ? [for (final m in p.models) m.id == model.id ? model : m]
              : [...p.models, model],
        );
      });

  void removeModel(String providerId, String modelId) =>
      update((s) => s.copyWith(
            providers: [
              for (final p in s.providers)
                p.id == providerId
                    ? p.copyWith(
                        models: p.models.where((m) => m.id != modelId).toList(),
                      )
                    : p,
            ],
            pool: s.pool
                .where((e) =>
                    !(e.providerId == providerId && e.modelId == modelId))
                .toList(),
          ));

  // ------------------------------------------------------------- key pool CRUD

  void saveApiKey(String providerId, String secret) {
    final trimmed = secret.trim();
    final first = keysOf(providerId).firstOrNull;
    if (first == null) {
      if (trimmed.isNotEmpty) {
        addKey(providerId, label: 'Default', secret: trimmed);
      }
    } else if (trimmed.isEmpty) {
      removeKey(providerId, first.id);
    } else {
      patchKey(providerId, first.id, secret: trimmed, enabled: true);
    }
  }

  ApiKeyEntry addKey(
    String providerId, {
    String label = '',
    required String secret,
    bool enabled = true,
  }) {
    final entry = ApiKeyEntry(
      id: _newId('key'),
      label: label.trim(),
      secret: secret.trim(),
      enabled: enabled,
    );
    _setKeys(providerId, [...keysOf(providerId), entry]);
    return entry;
  }

  /// Bulk-imports keys from multiline or comma-separated text, skipping duplicates.
  int importKeys(String providerId, String bulkText) {
    final existing = keysOf(providerId);
    final seen = existing.map((e) => e.secret).toSet();
    final added = <ApiKeyEntry>[];
    final lines = bulkText.split(RegExp(r'[\r\n,]+'));
    for (final raw in lines) {
      final token = raw.trim();
      if (token.isEmpty || !seen.add(token)) continue;
      added.add(ApiKeyEntry(
        id: _newId('key'),
        label: 'Key #${existing.length + added.length + 1}',
        secret: token,
      ));
    }
    if (added.isNotEmpty) _setKeys(providerId, [...existing, ...added]);
    return added.length;
  }

  void patchKey(
    String providerId,
    String keyId, {
    String? label,
    String? secret,
    bool? enabled,
  }) {
    final list = keysOf(providerId);
    if (!list.any((e) => e.id == keyId)) return;
    _setKeys(providerId, [
      for (final e in list)
        e.id == keyId
            ? e.copyWith(
                label: label?.trim(),
                secret: secret?.trim(),
                enabled: enabled,
              )
            : e,
    ]);
  }

  void moveKey(String providerId, String keyId, int delta) {
    final list = [...keysOf(providerId)];
    final idx = list.indexWhere((e) => e.id == keyId);
    final next = idx + delta;
    if (idx < 0 || next < 0 || next >= list.length) return;
    final item = list.removeAt(idx);
    list.insert(next, item);
    _setKeys(providerId, list);
  }

  void removeKey(String providerId, String keyId) => _setKeys(
        providerId,
        keysOf(providerId).where((e) => e.id != keyId).toList(),
      );

  bool restoreKeyPool(String providerId, Object? raw) {
    if (raw is! List) return false;
    final entries = _parseKeyList(raw, keepIds: false);
    if (entries.isEmpty) return false;
    _setKeys(providerId, entries);
    return true;
  }

  void _setKeys(String providerId, List<ApiKeyEntry> entries) {
    if (entries.isEmpty) {
      _keys.remove(providerId);
      _sp.remove('$_keyPrefix$providerId');
    } else {
      _keys[providerId] = entries;
      _sp.setString(
        '$_keyPrefix$providerId',
        jsonEncode(entries.map((e) => e.toJson()).toList()),
      );
    }
    notifyListeners();
  }

  // ------------------------------------------------------------- model pool CRUD

  PoolEntry? addPoolEntry(
    String providerId,
    String modelId, {
    int weight = 10,
    ModelParams params = ModelParams.none,
  }) {
    if (_settings.pool
        .any((e) => e.providerId == providerId && e.modelId == modelId)) {
      return null;
    }
    final entry = PoolEntry(
      id: _newId('pool'),
      providerId: providerId,
      modelId: modelId,
      weight: weight.clamp(1, 1000),
      params: params,
    );
    update((s) => s.copyWith(pool: [...s.pool, entry]));
    return entry;
  }

  void patchPoolEntry(
    String entryId, {
    int? weight,
    bool? enabled,
    ModelParams? params,
  }) =>
      update((s) => s.copyWith(
            pool: [
              for (final e in s.pool)
                e.id == entryId
                    ? e.copyWith(
                        weight: weight,
                        enabled: enabled,
                        params: params,
                      )
                    : e,
            ],
          ));

  void removePoolEntry(String entryId) => update((s) => s.copyWith(
        pool: s.pool.where((e) => e.id != entryId).toList(),
      ));

  void togglePoolEntry(String entryId) {
    final entry = _settings.pool.where((e) => e.id == entryId).firstOrNull;
    if (entry != null) patchPoolEntry(entryId, enabled: !entry.enabled);
  }

  /// Turns on the built-in free Object2 Relay, fetches its models, and registers `auto` in the pool.
  Future<String> enableRelay() async {
    var provider = providerOf(relayProviderId);
    if (provider == null) {
      addProvider(buildRelayProvider());
      provider = providerOf(relayProviderId)!;
    }
    if (!provider.enabled) {
      patchProvider(relayProviderId, (p) => p.copyWith(enabled: true));
      provider = providerOf(relayProviderId)!;
    }
    saveApiKey(relayProviderId, relayPublicKey);

    final result = await gateway.listModels(provider);
    if (result.ok) {
      patchProvider(
        relayProviderId,
        (p) => p.copyWith(
          models: result.models,
          modelsFetchedAt: result.fetchedAt,
          modelsSource: result.source,
        ),
      );
    }

    update((s) => s.copyWith(
          pool: [
            ...s.pool.where((e) => e.providerId != relayProviderId),
            const PoolEntry(
              id: 'pool_relay_auto',
              providerId: relayProviderId,
              modelId: 'auto',
              weight: 10,
              enabled: true,
            ),
          ],
        ));
    return result.warning ?? '';
  }

  // ------------------------------------------------------- compaction checkpoints

  ({Provider provider, String modelId})? summaryTarget(
    CompactionSettings cp,
    ModelRef? fallback,
  ) {
    if (cp.providerId.isNotEmpty && cp.modelId.isNotEmpty) {
      final p = findProvider(settings, cp.providerId);
      if (p != null &&
          p.enabled &&
          hasUsableKey(p.id) &&
          findModel(settings, p.id, cp.modelId) != null) {
        return (provider: p, modelId: cp.modelId);
      }
    }
    if (fallback != null) {
      final p = findProvider(settings, fallback.providerId);
      if (p != null && p.enabled && hasUsableKey(p.id)) {
        return (provider: p, modelId: fallback.modelId);
      }
    }
    final pool = activePool(settings);
    for (final entry in pool) {
      final p = findProvider(settings, entry.providerId);
      if (p != null && p.enabled && hasUsableKey(p.id)) {
        return (provider: p, modelId: entry.modelId);
      }
    }
    return null;
  }

  Compaction? compactionOf(String chatId) => _compactions[chatId];

  void setCompaction(String chatId, Compaction? value) {
    if (value == null) {
      _compactions.remove(chatId);
      _sp.remove('$_compactionPrefix$chatId');
    } else {
      _compactions[chatId] = value;
      _sp.setString('$_compactionPrefix$chatId', jsonEncode(value.toJson()));
    }
  }

  @override
  void dispose() {
    requestLog.dispose();
    super.dispose();
  }
}

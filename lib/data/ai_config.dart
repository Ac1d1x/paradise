import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/x.dart';
import 'ai/adapter.dart';
import 'ai/compaction.dart';
import 'ai/gateway.dart';
import 'ai/health.dart';
import 'ai/provider_model.dart';
import 'ai/registry.dart';
import 'ai/request_log.dart';

const _settingsKey = 'ai.settings';
const _keyPrefix = 'paradise.keys.';
const _legacyKeyPrefix = 'paradise.key.';

// the providers the app ships with
List<Provider> _seedProviders() => [
      Provider.defaults(
        id: 'openai',
        name: 'OpenAI',
        kind: ProviderKind.openaiResponses,
        baseUrl: 'https://api.openai.com/v1',
        chatPath: '/responses',
        builtIn: true,
      ),
      Provider.defaults(
        id: 'anthropic',
        name: 'Anthropic',
        kind: ProviderKind.anthropic,
        baseUrl: 'https://api.anthropic.com/v1',
        chatPath: '/messages',
        authStyle: AuthStyle.xApiKey,
        builtIn: true,
      ),
      Provider.defaults(
        id: 'gemini',
        name: 'Google Gemini',
        kind: ProviderKind.gemini,
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
        chatPath: '/models',
        authStyle: AuthStyle.googHeader,
        builtIn: true,
      ),
      Provider.defaults(
        id: 'deepseek',
        name: 'DeepSeek',
        kind: ProviderKind.openaiChat,
        baseUrl: 'https://api.deepseek.com/v1',
        builtIn: true,
      ),
      Provider.defaults(
        id: 'openrouter',
        name: 'OpenRouter',
        kind: ProviderKind.openaiChat,
        baseUrl: 'https://openrouter.ai/api/v1',
        builtIn: true,
      ),
      Provider.defaults(
        id: 'siliconflow',
        name: 'SiliconFlow',
        kind: ProviderKind.openaiChat,
        baseUrl: 'https://api.siliconflow.cn/v1',
        builtIn: true,
      ),
      // the community relay behind the onboarding one-tap. Serves a daily
      // blind-test model list under the shared key `public`, and only accepts
      // clients that send the app's own User-Agent, which every request here
      // already carries. `relay: true` keeps its `auto` id away from the
      // cross-provider catalog match (and OpenRouter's 2M window with it).
      Provider.defaults(
        id: 'relay',
        name: 'Object2 Relay',
        kind: ProviderKind.openaiChat,
        baseUrl: 'https://relay.x0.fan/v1',
        builtIn: true,
        relay: true,
      ),
    ];

/// The id of the built-in free relay provider, the one the onboarding enables.
const relayProviderId = 'relay';

/// The shared key the relay accepts. Not a secret: access is gated on the
/// client User-Agent, the key only marks the request as coming through the
/// public lane.
const relayPublicKey = 'public';

AiSettings defaultAiSettings() => AiSettings(
      providers: _seedProviders(),
      chain: const [],
      replyMode: ReplyMode.full,
      temperature: 1,
      maxOutput: 0,
      firstBubbleDelayMs: 1000,
      bubbleGapScale: 1,
      pacingJitter: 0.35,
      stripMarkdownInCharacterMode: true,
      compaction: const CompactionSettings(),
    );

// anything malformed is dropped rather than crashing the settings screen
AiSettings sanitizeAiSettings(Object? value) {
  final base = defaultAiSettings();
  if (value is! Map) return base;
  final raw = value.cast<String, dynamic>();

  List<Provider> providers;
  if (raw['providers'] is List) {
    providers = [
      for (final e in raw['providers'] as List)
        if (e is Map && (e['id'] as String? ?? '').isNotEmpty) Provider.fromJson(e.cast<String, dynamic>()),
    ];
    if (providers.isEmpty) providers = base.providers;
  } else {
    providers = base.providers;
  }

  final knownIds = providers.map((p) => p.id).toSet();
  final chain = [
    if (raw['chain'] is List)
      for (final e in raw['chain'] as List)
        if (e is Map && knownIds.contains(e['providerId']) && (e['modelId'] as String? ?? '').isNotEmpty) ChainNode.fromJson(e.cast<String, dynamic>()),
  ];

  final imageProviderId = raw['imageProviderId'];
  final imageModelId = raw['imageModelId'];
  final imageSize = raw['imageSize'];
  final historyImages = raw['historyImages'];

  return AiSettings(
    providers: providers,
    chain: chain,
    replyMode: replyModeOf(raw['replyMode'] as String? ?? 'full'),
    temperature: (raw['temperature'] as num?)?.toDouble() ?? base.temperature,
    maxOutput: (raw['maxOutput'] as num?)?.toInt() ?? base.maxOutput,
    firstBubbleDelayMs: (raw['firstBubbleDelayMs'] as num?)?.toInt() ?? base.firstBubbleDelayMs,
    bubbleGapScale: (raw['bubbleGapScale'] as num?)?.toDouble() ?? base.bubbleGapScale,
    pacingJitter: (raw['pacingJitter'] as num?)?.toDouble() ?? base.pacingJitter,
    stripMarkdownInCharacterMode: raw['stripMarkdownInCharacterMode'] as bool? ?? true,
    compaction: raw['compaction'] is Map ? CompactionSettings.fromJson((raw['compaction'] as Map).cast<String, dynamic>()) : base.compaction,
    userAgent: raw['userAgent'] as String? ?? '',
    globalHeaders: [if (raw['globalHeaders'] is List) for (final e in raw['globalHeaders'] as List) if (e is Map) KeyValue.fromJson(e.cast<String, dynamic>())],
    imageProviderId: imageProviderId is String ? imageProviderId : base.imageProviderId,
    imageModelId: imageModelId is String ? imageModelId : base.imageModelId,
    imageSize: imageSize is String ? imageSize : base.imageSize,
    historyImages: historyImages is num && historyImages.isFinite ? historyImages.toInt().clamp(0, maxHistoryImages) : base.historyImages,
    net: NetPolicy.fromJson(raw['net']),
    cooldownEnabled: raw['cooldownEnabled'] is bool ? raw['cooldownEnabled'] as bool : base.cooldownEnabled,
    requestLogEnabled: raw['requestLogEnabled'] is bool ? raw['requestLogEnabled'] as bool : base.requestLogEnabled,
  );
}

class KeyEntry {
  const KeyEntry({required this.id, required this.label, required this.secret, this.enabled = true});

  final String id;
  final String label;
  final String secret;
  final bool enabled;

  KeyEntry copyWith({String? label, String? secret, bool? enabled}) => KeyEntry(
    id: id, label: label ?? this.label, secret: secret ?? this.secret, enabled: enabled ?? this.enabled,
  );

  Map<String, dynamic> toJson({bool includeId = true}) => {
    if (includeId) 'id': id, 'label': label, 'secret': secret, 'enabled': enabled,
  };

  static KeyEntry? fromJson(Object? raw, {required String id, bool keepId = true}) {
    if (raw is! Map || raw['secret'] is! String) return null;
    final storedId = raw['id'];
    return KeyEntry(
      id: keepId && storedId is String && storedId.isNotEmpty ? storedId : id,
      label: raw['label'] is String ? raw['label'] as String : '',
      secret: (raw['secret'] as String).trim(),
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : true,
    );
  }
}

/// Owns the provider list, the fallback chain and every per provider API key.
///
/// Keys live under their own pref so removing a provider cannot leak its
/// secret, and the settings blob never carries key material.
class AiConfig extends ChangeNotifier {
  AiConfig._(this._sp);

  final SharedPreferences _sp;

  AiSettings _settings = defaultAiSettings();
  final Map<String, List<KeyEntry>> _keys = {};
  final Map<String, Compaction> _compactions = {};
  final health = HealthBook();
  late final requestLog = RequestLog(secrets: () => allSecrets);
  late final gateway = AiGateway(this);
  int _seq = 0;

  /// True once this install has saved an AI configuration. A blank device has
  /// the built-in providers in memory but nothing on disk, which is what lets
  /// a merge restore its first backup while an initialized device keeps the
  /// providers, chain and keys it is already using.
  bool _storedSettings = false;
  bool get hasStoredSettings => _storedSettings;

  AiSettings get settings => _settings;
  Map<String, Compaction> get compactions => Map.unmodifiable(_compactions);

  List<KeyEntry> keysOf(String providerId) => List.unmodifiable(_keys[providerId] ?? const <KeyEntry>[]);

  List<KeyEntry> usableKeys(String providerId) => [
    for (final entry in _keys[providerId] ?? const <KeyEntry>[])
      if (entry.enabled && entry.secret.isNotEmpty) entry,
  ];

  bool hasUsableKey(String providerId) => usableKeys(providerId).isNotEmpty;

  Iterable<String> get allSecrets => _keys.values.expand((pool) => pool.map((entry) => entry.secret));

  String keyOf(String providerId) => usableKeys(providerId).firstOrNull?.secret ?? '';

  bool get ready => chainReady(_settings);

  bool hasAnyKey() => _settings.providers.any((p) => hasUsableKey(p.id));

  String get chainSummary {
    final nodes = activeChain(_settings);
    if (nodes.isEmpty) return hasAnyKey() ? L10n.current.aiSummaryNoNodes : L10n.current.aiSummaryNoKey;
    return nodes.map((node) {
      final provider = findProvider(_settings, node.providerId);
      final tries = node.retries > 0 ? ' x${node.retries + 1}' : '';
      return '${provider?.name ?? node.providerId} - ${node.modelId}$tries';
    }).join('  |  ');
  }

  static Future<AiConfig> load() async {
    final sp = await SharedPreferences.getInstance();
    final c = AiConfig._(sp);

    AiRegistryCache.reader = () => sp.getString('ai.catalog');
    AiRegistryCache.writer = (v) => sp.setString('ai.catalog', v);

    final raw = sp.getString(_settingsKey);
    if (raw == null) {
      c._settings = defaultAiSettings();
      await c._migrateLegacy();
    } else {
      var olderSchema = false;
      try {
        final decoded = jsonDecode(raw);
        c._settings = sanitizeAiSettings(decoded);
        c._storedSettings = true;
        olderSchema = decoded is Map && (decoded['schema'] == null ||
          (decoded['schema'] is int && (decoded['schema'] as int) < AiSettings.schemaVersion));
      } catch (_) {
        c._settings = defaultAiSettings();
      }
      if (c._ensureBuiltIns() || olderSchema) c._save().ignore();
    }

    for (final provider in c._settings.providers) {
      if (!c._keys.containsKey(provider.id)) await c._loadKeyPool(provider.id);
    }
    c._loadCompactions();
    return c;
  }

  /// A stored provider list predates the built-in relay on upgrades. Re-add
  /// any missing built-in seed, keeping the stored copy when it is there (the
  /// user may have edited its name or list, and their copy wins).
  bool _ensureBuiltIns() {
    final missing = _seedProviders().where((seed) => !_settings.providers.any((p) => p.id == seed.id)).toList();
    if (missing.isEmpty) return false;
    _settings = _settings.copyWith(providers: [..._settings.providers, ...missing]);
    return true;
  }

  /// The pre chain build stored one flat base/key/model triple.
  /// Fold it into a single provider and a one node chain so nothing is lost.
  Future<void> _migrateLegacy() async {
    final base = _sp.getString('base');
    final key = _sp.getString('key') ?? '';
    final model = _sp.getString('model') ?? '';
    if (base == null && key.isEmpty) return;
    final provider = Provider.defaults(
      id: 'legacy',
      name: 'My Provider',
      baseUrl: base?.trim().isNotEmpty == true ? base!.trim() : 'https://api.openai.com/v1',
    );
    _settings = _settings.copyWith(
      providers: [..._settings.providers, provider],
      chain: [
        if (model.trim().isNotEmpty)
          ChainNode(id: 'node_legacy', providerId: 'legacy', modelId: model.trim(), retries: 1, enabled: true),
      ],
    );
    if (key.trim().isNotEmpty) {
      await _loadKeyPool(provider.id, flatKey: key);
      if (_sp.getString('$_keyPrefix${provider.id}') == null) return;
    }
    await _save();
  }

  Future<void> _loadKeyPool(String providerId, {String? flatKey}) async {
    final oldPref = '$_legacyKeyPrefix$providerId';
    final newPref = '$_keyPrefix$providerId';
    final legacy = (_sp.getString(oldPref) ?? flatKey ?? '').trim();
    final stored = _sp.getString(newPref);
    if (stored != null) {
      try {
        final raw = jsonDecode(stored);
        if (raw is List) {
          final entries = _readPool(raw, keepIds: true);
          if (raw.isEmpty || entries.isNotEmpty) {
            if (entries.isNotEmpty) _keys[providerId] = entries;
            if (_sp.containsKey(oldPref)) await _sp.remove(oldPref);
            return;
          }
        }
      } catch (_) {}
    }
    if (legacy.isEmpty) return;
    final entries = [KeyEntry(id: 'k1', label: '\u9ed8\u8ba4', secret: legacy)];
    _keys[providerId] = entries;
    try {
      if (await _writePool(providerId, entries)) {
        if (_sp.containsKey(oldPref)) await _sp.remove(oldPref);
      } else {
        await _sp.reload();
      }
    } catch (_) {
      await _sp.reload();
    }
  }

  List<KeyEntry> _readPool(List<dynamic> raw, {required bool keepIds}) {
    final entries = <KeyEntry>[];
    final used = <String>{};
    for (final item in raw) {
      final entry = KeyEntry.fromJson(item, id: _newId('key'), keepId: keepIds);
      if (entry != null && used.add(entry.id)) entries.add(entry);
    }
    return entries;
  }

  void _loadCompactions() {
    for (final key in _sp.getKeys()) {
      if (!key.startsWith('ai.compaction.')) continue;
      try {
        final j = jsonDecode(_sp.getString(key)!) as Map<String, dynamic>;
        _compactions[key.substring('ai.compaction.'.length)] = Compaction.fromJson(j);
      } catch (_) {}
    }
  }

  Future<bool> _save() {
    _storedSettings = true;
    return _sp.setString(_settingsKey, jsonEncode(_settings.toJson()));
  }

  void _drop(Iterable<String> previousProviders) {
    // a provider gone from the list must not keep its secret around
    final live = _settings.providers.map((p) => p.id).toSet();
    for (final id in {...previousProviders, ..._keys.keys}) {
      if (!live.contains(id)) {
        _keys.remove(id);
        _sp.remove('$_legacyKeyPrefix$id');
        _sp.remove('$_keyPrefix$id');
        health.reset(providerId: id);
      }
    }
  }

  void update(AiSettings Function(AiSettings) patch) {
    final previousProviders = _settings.providers.map((provider) => provider.id).toList();
    _settings = patch(_settings);
    _drop(previousProviders);
    _save();
    notifyListeners();
  }

  void saveApiKey(String providerId, String value) {
    final trimmed = value.trim();
    final first = keysOf(providerId).firstOrNull;
    if (first == null) {
      if (trimmed.isNotEmpty) addKey(providerId, label: '\u9ed8\u8ba4', secret: trimmed);
    } else if (trimmed.isEmpty) {
      removeKey(providerId, first.id);
    } else {
      patchKey(providerId, first.id, secret: trimmed, enabled: true);
    }
  }

  KeyEntry addKey(String providerId, {required String label, required String secret, bool enabled = true}) {
    final entry = KeyEntry(id: _newId('key'), label: label.trim(), secret: secret.trim(), enabled: enabled);
    _setKeyPool(providerId, [...keysOf(providerId), entry]);
    return entry;
  }

  void patchKey(String providerId, String keyId, {String? label, String? secret, bool? enabled}) {
    final entries = keysOf(providerId);
    if (!entries.any((entry) => entry.id == keyId)) return;
    if (secret != null || enabled != null) health.reset(providerId: providerId, keyId: keyId);
    _setKeyPool(providerId, [
      for (final entry in entries)
        if (entry.id == keyId) entry.copyWith(label: label?.trim(), secret: secret?.trim(), enabled: enabled) else entry,
    ]);
  }

  void removeKey(String providerId, String keyId) {
    health.reset(providerId: providerId, keyId: keyId);
    _setKeyPool(providerId, keysOf(providerId).where((entry) => entry.id != keyId).toList());
  }

  bool restoreKeyPool(String providerId, Object? raw) {
    if (raw is! List) return false;
    final entries = _readPool(raw, keepIds: false);
    if (entries.isEmpty) return false;
    health.reset(providerId: providerId);
    _setKeyPool(providerId, entries);
    return true;
  }

  void _setKeyPool(String providerId, List<KeyEntry> entries) {
    if (entries.isEmpty) {
      _keys.remove(providerId);
    } else {
      _keys[providerId] = entries;
    }
    _writePool(providerId, entries).then((saved) {
      if (saved) _sp.remove('$_legacyKeyPrefix$providerId');
    });
    notifyListeners();
  }

  Future<bool> _writePool(String providerId, List<KeyEntry> entries) => _sp.setString(
    '$_keyPrefix$providerId', jsonEncode(entries.map((entry) => entry.toJson()).toList()),
  );

  @override
  void dispose() {
    health.dispose();
    requestLog.dispose();
    super.dispose();
  }

  void patchProvider(String providerId, void Function(Provider p) patch) => update((s) => s.copyWith(
        providers: [for (final p in s.providers) if (p.id == providerId) _patched(p, patch) else p],
      ));

  Provider _patched(Provider p, void Function(Provider) patch) {
    final copy = p.copy();
    patch(copy);
    return copy;
  }

  void addProvider(Provider provider) => update((s) => s.copyWith(providers: [...s.providers, provider]));

  void removeProvider(String providerId) => update((s) => s.copyWith(
        providers: s.providers.where((p) => p.id != providerId).toList(),
        chain: s.chain.where((n) => n.providerId != providerId).toList(),
      ));

  Provider? providerOf(String providerId) => findProvider(_settings, providerId);

  /// Whether the built-in relay is usable: the provider exists and its key is
  /// set. The onboarding step and the settings row both read this.
  bool get relayEnabled => hasUsableKey(relayProviderId) && providerOf(relayProviderId)?.enabled == true;

  /// Turns the free relay on: stores the shared key and builds the default
  /// chain of just `auto`. Returns the warning text from the fetch, empty
  /// when the list came back clean.
  ///
  /// The chain replaces only previous relay-only nodes; a user chain with
  /// their own provider stays untouched because this is only called before
  /// one exists (first run) or from the relay card itself.
  Future<String> enableRelay() async {
    var provider = providerOf(relayProviderId);
    if (provider == null) return L10n.current.errorUnknown;
    if (!provider.enabled) {
      patchProvider(relayProviderId, (current) => current.enabled = true);
      provider = providerOf(relayProviderId)!;
    }
    saveApiKey(relayProviderId, relayPublicKey);

    final result = await gateway.listModels(provider);
    if (result.ok) {
      patchProvider(relayProviderId, (p) {
        p.models = result.models;
        p.modelsFetchedAt = result.fetchedAt;
        p.modelsSource = result.source;
      });
    }

    // Auto only. The model list is still fetched and cached so the picker can
    // show everything, but the fallback chain stays on the one moving target
    // instead of pinning the free models of the day.
    update((s) => s.copyWith(chain: [
          ...s.chain.where((n) => n.providerId != relayProviderId),
          ChainNode(id: 'node_relay_auto', providerId: relayProviderId, modelId: 'auto', retries: 1, enabled: true),
        ]));
    return result.warning ?? '';
  }

  void addChainNode(String providerId, String modelId) {
    if (_settings.chain.any((n) => n.providerId == providerId && n.modelId == modelId)) return;
    final node = ChainNode(id: _newId('node'), providerId: providerId, modelId: modelId, retries: 1, enabled: true);
    update((s) => s.copyWith(chain: [...s.chain, node]));
  }

  void removeChainNode(String nodeId) => update((s) => s.copyWith(chain: s.chain.where((n) => n.id != nodeId).toList()));

  void moveChainNode(String nodeId, int delta) => update((s) {
        final list = [...s.chain];
        final index = list.indexWhere((n) => n.id == nodeId);
        final target = index + delta;
        if (index < 0 || target < 0 || target >= list.length) return s;
        final moved = list.removeAt(index);
        list.insert(target, moved);
        return s.copyWith(chain: list);
      });

  void patchNode(String nodeId, {int? retries, bool? enabled, ModelParams? params, NetPolicy? net, bool inheritNet = false}) => update((s) => s.copyWith(
        chain: [for (final n in s.chain) if (n.id == nodeId) n.copyWith(retries: retries, enabled: enabled, params: params, net: net, inheritNet: inheritNet) else n],
      ));

  void duplicateNode(ChainNode node) => update((s) => s.copyWith(chain: [
    for (final current in s.chain) ...[current, if (current.id == node.id) current.copyWith(id: _newId('node'))],
  ]));

  void setChainRetries(String nodeId, int retries) => patchNode(nodeId, retries: retries < 0 ? 0 : (retries > 4 ? 4 : retries));

  void toggleChainNode(String nodeId) {
    final node = _settings.chain.where((n) => n.id == nodeId).firstOrNull;
    if (node != null) patchNode(nodeId, enabled: !node.enabled);
  }

  void patchCompaction(CompactionSettings Function(CompactionSettings) patch) => update((s) => s.copyWith(compaction: patch(s.compaction)));

  void setHistoryImages(int count) => update((s) => s.copyWith(historyImages: count.clamp(0, maxHistoryImages)));

  String _newId(String prefix) => '$prefix${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  Compaction? compactionOf(String chatId) => _compactions[chatId];

  void setCompaction(String chatId, Compaction? value) {
    if (value == null) {
      _compactions.remove(chatId);
      _sp.remove('ai.compaction.$chatId');
    } else {
      _compactions[chatId] = value;
      _sp.setString('ai.compaction.$chatId', jsonEncode(value.toJson()));
    }
  }

  /// The node a summary is written by: the one the user picked in the settings,
  /// or the model that is answering when they picked none.
  ///
  /// The row existed but nothing read it, so a chat set to summarise with a
  /// cheap model quietly paid for the expensive one instead. A pick that cannot
  /// run at all falls back rather than failing: the reply matters more than the
  /// summary it was going to be written by.
  ChainNode? summaryNode(ChainNode? fallback) {
    final cp = _settings.compaction;
    if (cp.providerId.isEmpty || cp.modelId.isEmpty) return fallback;
    if (providerOf(cp.providerId)?.enabled != true || !hasUsableKey(cp.providerId)) return fallback;
    if (findModel(_settings, cp.providerId, cp.modelId) == null) return fallback;
    final selected = ChainNode(id: 'compaction', providerId: cp.providerId, modelId: cp.modelId, retries: 1);
    return gateway.plan(nodes: [selected]).runnable ? selected : fallback;
  }

  /// Everything one reply needs, assembled in a single place.
  ///
  /// [node] is the model this chat would actually answer with, which a persona
  /// override may have replaced; the window it reports is the one the
  /// transcript has to fit, not the global chain's first entry.
  ChatPlan planFor({
    required List<ChatTurn> turns,
    required String system,
    ChainNode? node,
    bool allowCompaction = true,
  }) {
    final nodes = activeChain(_settings);
    final first = node ?? (nodes.isEmpty ? null : nodes.first);
    final window = first == null ? unknownContext : contextWindowOf(_settings, first);
    final cp = _settings.compaction;
    final shouldCompact = allowCompaction && cp.enabled && window > 0 && needsCompaction(turns, window, cp.triggerRatio, system: system);
    return ChatPlan(
      nodes: nodes,
      contextWindow: window,
      needsCompaction: shouldCompact,
      compaction: cp,
      system: system,
    );
  }
}

class ChatPlan {
  const ChatPlan({required this.nodes, required this.contextWindow, required this.needsCompaction, required this.compaction, required this.system});

  final List<ChainNode> nodes;
  final int contextWindow;
  final bool needsCompaction;
  final CompactionSettings compaction;
  final String system;
}

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'model_catalog.dart';
import 'model_id.dart';
import 'schema.dart';

const _catalogUrl = 'https://models.dev/api.json';
const _cacheTtl = Duration(days: 14);
// models.dev answers in seconds on a fast link but crawls at a few KB/s from
// networks that need a long handshake, so give the pull real headroom
const _fetchTimeout = Duration(seconds: 30);

// the remote feed and the bundled subset are both flattened into this shape so
// every lookup below works against one type
typedef Catalog = Map<String, CatalogProvider>;

Catalog? _remote;
Future<Catalog>? _pending;
int _epoch = 0;

Future<Catalog> _loadRemote() {
  if (_remote != null) return Future.value(_remote);
  final epoch = _epoch;
  return _pending ??= _fetchRemote(epoch).whenComplete(() {
    if (_epoch == epoch) {
      _pending = null;
    }
  });
}

Future<Catalog> _fetchRemote(int epoch) async {
  final cached = _readCache();
  if (cached != null && DateTime.now().millisecondsSinceEpoch - cached.at < _cacheTtl.inMilliseconds && cached.data.isNotEmpty) {
    _remote = cached.data;
    return cached.data;
  }
  try {
    final res = await http.get(Uri.parse(_catalogUrl)).timeout(_fetchTimeout);
    if (res.statusCode != 200) throw AiRegistryException('catalog ${res.statusCode}');
    final parsed = jsonDecode(utf8.decode(res.bodyBytes));
    if (parsed is Map<String, dynamic>) {
      final data = _normalize(parsed);
      if (epoch != _epoch) {
        return data;
      }
      _remote = data;
      // Persist normalized model capabilities in the compact cache.
      _writeCache(data);
      return data;
    }
  } catch (_) {
    // offline: the bundled catalog subset still covers the common models
  }
  if (epoch != _epoch) {
    return const {};
  }
  _remote = cached != null && cached.data.isNotEmpty ? cached.data : const {};
  return _remote ?? const {};
}

class AiRegistryException implements Exception {
  AiRegistryException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Bumped whenever the stored shape changes. Caches written by an older shape
/// are unreadable, so they are discarded instead of being parsed into zeroes.
const _cacheVersion = 3;

({int at, Catalog data})? _readCache() {
  // cache is injected by the store so this module stays free of shared prefs
  return decodeCatalogCache(AiRegistryCache.read());
}

({int at, Catalog data})? decodeCatalogCache(String? raw) {
  if (raw == null) return null;
  try {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    if (j['v'] == 4) {
      final providers = <String, CatalogProvider>{};
      for (final provider in (j['data'] as Map).entries) {
        final fields = provider.value as List;
        final models = <String, CatalogModel>{};
        for (final entry in (fields[2] as Map).entries) {
          final m = entry.value as List;
          models[entry.key] = CatalogModel(m[0], m[1], m[2], m[3], m[4], video: m[5], pdf: m[6]);
        }
        providers[provider.key] = CatalogProvider(fields[0], models, fields[1]);
      }
      return (at: j['at'] as int, data: providers);
    }
    if (j['v'] != _cacheVersion) return null;
    return (at: (j['at'] as num).toInt(), data: _normalize(j['data']));
  } catch (_) {
    return null;
  }
}

String encodeCatalogCache(Catalog catalog, int at) => jsonEncode({
  'v': 4,
  'at': at,
  'data': {
    for (final provider in catalog.entries)
      provider.key: [provider.value.name, provider.value.api, {
        for (final MapEntry(key: id, value: m) in provider.value.models.entries)
          id: [m.n, m.c, m.max, m.vision, m.r, m.video, m.pdf],
      }],
  },
});

void _writeCache(Catalog data) => AiRegistryCache.write(
    encodeCatalogCache(data, DateTime.now().millisecondsSinceEpoch));

Catalog _normalize(Map raw) {
  final out = <String, CatalogProvider>{};
  raw.forEach((key, value) {
    if (value is! Map) return;
    final models = <String, CatalogModel>{};
    final rawModels = value['models'];
    if (rawModels is Map) {
      rawModels.forEach((id, m) {
        if (m is! Map) return;
        final modalities = m['modalities'];
        final input = modalities is Map && modalities['input'] is List ? (modalities['input'] as List).cast<String>() : const <String>[];
        final limit = m['limit'];
        models[id as String] = CatalogModel(
          m['name'] as String? ?? id,
          (limit is Map ? (limit['context'] as num?)?.toInt() : null) ?? 0,
          (limit is Map ? (limit['output'] as num?)?.toInt() : null) ?? 0,
          modalities == null ? m['attachment'] == true : input.contains('image'),
          m['reasoning'] == true,
          pdf: input.contains('pdf'),
          video: input.contains('video'),
        );
      });
    }
    out[key as String] = CatalogProvider(value['name'] as String? ?? key, models, value['api'] as String?);
  });
  return out;
}

// open router style ids carry a provider prefix the catalog does not
List<String> _candidateKeys(String providerId) {
  final base = normalizeModelId(providerId);
  const alias = {
    'google': 'google',
    'gemini': 'google',
    'googledeepmind': 'google',
    'xai': 'xai',
    'grok': 'xai',
    'x-ai': 'xai',
    'qwen': 'alibaba',
    'dashscope': 'alibaba',
    'tongyi': 'alibaba',
    'glm': 'zhipuai',
    'zhipu': 'zhipuai',
    'zhipuai': 'zhipuai',
    'moonshot': 'moonshotai',
    'kimi': 'moonshotai',
    'moonshotai': 'moonshotai',
    'openrouter': 'openrouter',
    'siliconflow': 'siliconflow',
    'deepseek': 'deepseek',
    'openai': 'openai',
    'anthropic': 'anthropic',
  };
  return [base, alias[base] ?? base, base.replaceFirst(RegExp(r'^ai-'), '')];
}

CatalogModel? _lookupIn(Catalog source, String providerId, String modelId, [String? modelName]) {
  final wanted = normalizeModelId(modelId);
  // vendors list a friendlier display name than the catalog key, so the name
  // is real evidence too
  final wantedName = modelName == null ? '' : normalizeModelId(modelName);
  for (final key in _candidateKeys(providerId)) {
    final models = source[key]?.models;
    if (models == null) continue;
    final direct = models[modelId];
    if (direct != null) return direct;
    for (final entry in models.entries) {
      if (normalizeModelId(entry.key) == wanted) return entry.value;
      if (wantedName.isNotEmpty && normalizeModelId(entry.value.n) == wantedName) return entry.value;
    }
  }
  return null;
}

/// A relay is not a key models.dev knows about, so its provider lookup always
/// misses even though the model ids it hands out are the vendors own. Search
/// every provider by model id instead.
///
/// Only the same id in a different spelling counts: a relay may prefix a vendor
/// slug or use different separators, so `deepseek/deepseek-flash` and
/// `DeepSeek_Flash` are the same model. A merely similar id is never accepted,
/// so `deepseek-chat` cannot borrow `deepseek-v4-flash`.
CatalogModel? _matchModelId(Catalog source, String modelId) {
  final wanted = _tokens(modelId);
  if (wanted.isEmpty) return null;
  final vendor = wanted.first;
  CatalogModel? any;
  // the same id sits under many providers and each one reports the window it
  // is willing to serve, so the vendors own entry is the one that describes the
  // model rather than a relay that merely caps it
  CatalogModel? authoritative;
  for (final provider in source.entries) {
    for (final entry in provider.value.models.entries) {
      if (!_sameTokens(_tokens(entry.key), wanted)) continue;
      any ??= entry.value;
      if (_keysMatch(provider.key, vendor) || _apiIsVendor(provider.value, vendor)) {
        authoritative ??= entry.value;
      }
    }
  }
  return authoritative ?? any;
}

/// A provider whose key is the vendor named by the model id, e.g. deepseek.
bool _keysMatch(String providerId, String vendor) => normalizeModelId(providerId) == vendor;

/// The catalog entry carries the vendor api host, so `api.deepseek.com` counts
/// as the vendor even when the provider key is spelled differently.
bool _apiIsVendor(CatalogProvider provider, String vendor) {
  final api = provider.api;
  if (api == null || api.isEmpty) return false;
  return api.contains('.$vendor.') || api == 'https://api.$vendor.com';
}

bool _sameTokens(List<String> a, List<String> b) {
  if (a.isEmpty || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Lowercased dash separated tokens, with any vendor prefix dropped.
///
/// A trailing `latest` names the same model as the plain id, so it is dropped
/// rather than treated as a different one.
List<String> _tokens(String id) {
  final tail = id.contains('/') ? id.split('/').last : id;
  final parts = normalizeModelId(tail).split('-').where((t) => t.isNotEmpty).toList();
  if (parts.length > 1 && _latestAliases.contains(parts.last)) parts.removeLast();
  return parts;
}

/// Markers a relay appends to point at a moving target rather than a new model.
const _latestAliases = {'latest', 'preview'};

/// Searches the fetched models.dev feed first, then the bundled subset, so an
/// upstream model list that carries no metadata of its own still gets filled.
///
/// [crossProvider] turns off the last two fallbacks, the by-id search across
/// every provider. A relay hands out ids under its own name, so `auto` there
/// must not inherit the window of OpenRouter's `openrouter/auto` (2M context)
/// merely because the tokens match.
CatalogModel? _lookupAnywhere(String providerId, String modelId, [String? modelName, bool crossProvider = true]) {
  final hit = _lookupIn(_remote ?? const {}, providerId, modelId, modelName) ?? _lookupIn(modelCatalog, providerId, modelId, modelName);
  if (hit != null) return hit;
  if (!crossProvider) return null;
  return _matchModelId(_remote ?? const {}, modelId) ?? _matchModelId(modelCatalog, modelId);
}

void clearCatalogCache(String? Function() reader, void Function(String) writer) {
  if (AiRegistryCache.reader != reader || AiRegistryCache.writer != writer) {
    return;
  }
  AiRegistryCache.reader = null;
  AiRegistryCache.writer = null;
  resetCatalog();
}

/// Pulls the remote feed into memory once. Later synchronous lookups see it.
void restoreCatalog() {
  final cached = _readCache();
  _remote = cached != null && cached.data.isNotEmpty &&
      DateTime.now().millisecondsSinceEpoch - cached.at < _cacheTtl.inMilliseconds
      ? cached.data : null;
}

Future<void> warmCatalog() => _loadRemote().then((_) {});

/// Drops the memoised feed so the next lookup refetches. Tests swap the cache
/// seam out from under the module global and need a clean slate each time.
void resetCatalog() {
  _epoch++;
  _remote = null;
  _pending = null;
}

ModelEntry _toEntry(CatalogModel m, String id, String? name, ModelSource source) => ModelEntry(
      id: id,
      name: name ?? m.n,
      contextWindow: m.c,
      maxOutput: m.max,
      vision: m.vision,
      catalogPdf: m.pdf,
      reasoning: m.r,
      source: source,
    );

// fill missing capability fields from the catalog without overwriting api data
ModelEntry enrich(ModelEntry model, String providerId, {bool crossProvider = true}) {
  // a bare upstream entry carries no limits at all, so match it against the
  // fetched models.dev feed by id and by name, then the bundled subset
  final hit = _lookupAnywhere(providerId, model.id, model.name, crossProvider);
  if (hit == null) {
    // an id the catalog missed still carries capability hints
    final g = guessFromModelId(model.id);
    return model.copyWith(
      vision: model.vision || (g.vision ?? false),
      catalogPdf: false,
      reasoning: model.reasoning || (g.reasoning ?? false),
    );
  }
  final fromCatalog = _toEntry(hit, model.id, model.name, model.source == ModelSource.manual ? ModelSource.catalog : model.source);
  return model.copyWith(
    name: model.name.isNotEmpty ? model.name : fromCatalog.name,
    contextWindow: model.contextWindow == 0 ? fromCatalog.contextWindow : model.contextWindow,
    maxOutput: model.maxOutput == 0 ? fromCatalog.maxOutput : model.maxOutput,
    vision: model.vision || fromCatalog.vision,
    catalogPdf: fromCatalog.pdf,
    reasoning: model.reasoning || fromCatalog.reasoning,
  );
}

// used when the provider exposes no model list endpoint
Future<List<ModelEntry>> catalogModels(String providerId) async {
  final remote = await _loadRemote();
  for (final key in _candidateKeys(providerId)) {
    final models = remote[key]?.models;
    if (models != null) return models.entries.map((e) => _toEntry(e.value, e.key, null, ModelSource.catalog)).toList();
  }
  for (final key in _candidateKeys(providerId)) {
    final models = modelCatalog[key]?.models;
    if (models != null) return models.entries.map((e) => _toEntry(e.value, e.key, null, ModelSource.catalog)).toList();
  }
  return const [];
}

/// Every successful pull replaces the previous upstream list: an id the server
/// no longer returns disappears instead of lingering as a zombie. Hand-added
/// entries and per-model protocol overrides survive the pull.
List<ModelEntry> mergeModels(Provider provider, List<ModelEntry> fetched) {
  final cross = !provider.relay;
  final previous = {for (final m in provider.models) m.id: m};
  final byId = <String, ModelEntry>{};
  for (final model in fetched) {
    if (model.id.trim().isEmpty) continue;
    var enriched = enrich(model, provider.id, crossProvider: cross);
    final old = previous[model.id];
    if (old != null) {
      enriched = enriched.copyWith(
        protocolOverride: old.protocolOverride,
        pdf: old.pdfOverride,
        tools: old.tools,
        streaming: old.streaming,
      );
    }
    byId[model.id] = enriched;
  }
  for (final m in provider.models) {
    if (m.source == ModelSource.manual && !byId.containsKey(m.id)) {
      byId[m.id] = m;
    }
  }
  return byId.values.toList();
}

// the store owns persistence, this is the seam the registry reads through
abstract class AiRegistryCache {
  static String? Function()? reader;
  static void Function(String)? writer;

  static String? read() => reader?.call();
  static void write(String value) => writer?.call(value);
}

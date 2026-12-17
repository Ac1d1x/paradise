import 'registry.dart';

/// Wire protocol family spoken by a provider or individual model override.
enum ApiProtocol { openaiChat, openaiResponses, anthropic }

ApiProtocol protocolOf(String? raw) => switch (raw) {
      'openai-responses' => ApiProtocol.openaiResponses,
      'anthropic' => ApiProtocol.anthropic,
      _ => ApiProtocol.openaiChat,
    };

String protocolWire(ApiProtocol p) => switch (p) {
      ApiProtocol.openaiChat => 'openai-chat',
      ApiProtocol.openaiResponses => 'openai-responses',
      ApiProtocol.anthropic => 'anthropic',
    };

String protocolShortLabel(ApiProtocol p) => switch (p) {
      ApiProtocol.openaiChat => 'OpenAI Chat',
      ApiProtocol.openaiResponses => 'OpenAI Responses',
      ApiProtocol.anthropic => 'Anthropic Claude',
    };

String defaultChatPath(ApiProtocol p) => switch (p) {
      ApiProtocol.openaiChat => '/chat/completions',
      ApiProtocol.openaiResponses => '/responses',
      ApiProtocol.anthropic => '/messages',
    };

/// Credential transport style.
enum AuthMode { bearer, xApiKey, queryKey, customHeader }

AuthMode authModeOf(String? raw) => switch (raw) {
      'x-api-key' => AuthMode.xApiKey,
      'query-key' => AuthMode.queryKey,
      'custom-header' => AuthMode.customHeader,
      _ => AuthMode.bearer,
    };

String authModeWire(AuthMode m) => switch (m) {
      AuthMode.bearer => 'bearer',
      AuthMode.xApiKey => 'x-api-key',
      AuthMode.queryKey => 'query-key',
      AuthMode.customHeader => 'custom-header',
    };

enum TtsEngine { off, system, api }

TtsEngine ttsEngineOf(String? raw) => switch (raw) {
      'api' => TtsEngine.api,
      'off' => TtsEngine.off,
      _ => TtsEngine.system,
    };

enum ModelSource { api, catalog, manual, none }

ModelSource modelSourceOf(String? raw) => switch (raw) {
      'api' => ModelSource.api,
      'catalog' => ModelSource.catalog,
      'manual' => ModelSource.manual,
      _ => ModelSource.none,
    };

String modelSourceWire(ModelSource s) => switch (s) {
      ModelSource.api => 'api',
      ModelSource.catalog => 'catalog',
      ModelSource.manual => 'manual',
      ModelSource.none => 'none',
    };

enum ReasoningEffort { auto, off, low, medium, high }

enum InstructionRole { auto, system, developer }

enum MaxTokensField { auto, maxTokens, maxCompletionTokens }

enum ReasoningStyle {
  auto,
  openaiEffort,
  deepseekThinking,
  openrouterReasoning,
  anthropicBudget,
  anthropicAdaptive,
  none,
}

/// Explicit gateway compatibility flags (replaces brittle host-name heuristics).
class ProviderCompat {
  const ProviderCompat({
    this.instructionRole = InstructionRole.auto,
    this.maxTokensField = MaxTokensField.auto,
    this.reasoningStyle = ReasoningStyle.auto,
    this.streamUsage = true,
    this.promptCache = true,
    this.promptCacheKey = false,
    this.suppressReasoningSampling = false,
    this.sessionHeader = '',
  });

  static const defaults = ProviderCompat();

  final InstructionRole instructionRole;
  final MaxTokensField maxTokensField;
  final ReasoningStyle reasoningStyle;
  final bool streamUsage;
  final bool promptCache;
  final bool promptCacheKey;
  final bool suppressReasoningSampling;
  final String sessionHeader;

  ProviderCompat copyWith({
    InstructionRole? instructionRole,
    MaxTokensField? maxTokensField,
    ReasoningStyle? reasoningStyle,
    bool? streamUsage,
    bool? promptCache,
    bool? promptCacheKey,
    bool? suppressReasoningSampling,
    String? sessionHeader,
  }) =>
      ProviderCompat(
        instructionRole: instructionRole ?? this.instructionRole,
        maxTokensField: maxTokensField ?? this.maxTokensField,
        reasoningStyle: reasoningStyle ?? this.reasoningStyle,
        streamUsage: streamUsage ?? this.streamUsage,
        promptCache: promptCache ?? this.promptCache,
        promptCacheKey: promptCacheKey ?? this.promptCacheKey,
        suppressReasoningSampling: suppressReasoningSampling ?? this.suppressReasoningSampling,
        sessionHeader: sessionHeader ?? this.sessionHeader,
      );

  Map<String, dynamic> toJson() => {
        'instructionRole': instructionRole.name,
        'maxTokensField': maxTokensField.name,
        'reasoningStyle': reasoningStyle.name,
        'streamUsage': streamUsage,
        'promptCache': promptCache,
        'promptCacheKey': promptCacheKey,
        'suppressReasoningSampling': suppressReasoningSampling,
        if (sessionHeader.isNotEmpty) 'sessionHeader': sessionHeader,
      };

  static ProviderCompat fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    return ProviderCompat(
      instructionRole: InstructionRole.values
              .where((v) => v.name == raw['instructionRole'])
              .firstOrNull ??
          InstructionRole.auto,
      maxTokensField: MaxTokensField.values
              .where((v) => v.name == raw['maxTokensField'])
              .firstOrNull ??
          MaxTokensField.auto,
      reasoningStyle: ReasoningStyle.values
              .where((v) => v.name == raw['reasoningStyle'])
              .firstOrNull ??
          ReasoningStyle.auto,
      streamUsage: raw['streamUsage'] is bool ? raw['streamUsage'] as bool : true,
      promptCacheKey: raw['promptCacheKey'] as bool? ?? raw['reasoningStyle'] == 'openaiEffort',
      suppressReasoningSampling: raw['suppressReasoningSampling'] as bool? ?? raw['reasoningStyle'] == 'openaiEffort',
      promptCache: raw['promptCache'] is bool ? raw['promptCache'] as bool : true,
      sessionHeader: raw['sessionHeader'] as String? ?? '',
    );
  }
}

class ModelParams {
  const ModelParams({
    this.temperature,
    this.topP,
    this.maxOutput,
    this.reasoning = ReasoningEffort.auto,
  });

  static const none = ModelParams();
  static const _keep = Object();

  final double? temperature;
  final double? topP;
  final int? maxOutput;
  final ReasoningEffort reasoning;

  ModelParams copyWith({
    Object? temperature = _keep,
    Object? topP = _keep,
    Object? maxOutput = _keep,
    ReasoningEffort? reasoning,
  }) =>
      ModelParams(
        temperature: identical(temperature, _keep)
            ? this.temperature
            : (temperature as num?)?.toDouble(),
        topP: identical(topP, _keep) ? this.topP : (topP as num?)?.toDouble(),
        maxOutput:
            identical(maxOutput, _keep) ? this.maxOutput : maxOutput as int?,
        reasoning: reasoning ?? this.reasoning,
      );

  Map<String, dynamic> toJson() => {
        if (temperature != null) 'temperature': temperature,
        if (topP != null) 'topP': topP,
        if (maxOutput != null) 'maxOutput': maxOutput,
        if (reasoning != ReasoningEffort.auto) 'reasoning': reasoning.name,
      };

  static ModelParams fromJson(Object? raw) {
    if (raw is! Map) return none;
    return ModelParams(
      temperature: _finite(raw['temperature'])?.clamp(0, 2).toDouble(),
      topP: _finite(raw['topP'])?.clamp(0, 1).toDouble(),
      maxOutput: _finite(raw['maxOutput'])?.clamp(0, 2147483647).toInt(),
      reasoning: ReasoningEffort.values
              .where((v) => v.name == raw['reasoning'])
              .firstOrNull ??
          ReasoningEffort.auto,
    );
  }
}

class TimeoutPolicy {
  const TimeoutPolicy({
    this.connectMs = 20000,
    this.firstEventMs = 45000,
    this.idleMs = 60000,
    this.totalMs = 0,
  });

  const TimeoutPolicy.override({
    this.connectMs = 0,
    this.firstEventMs = 0,
    this.idleMs = 0,
    this.totalMs = 0,
  });

  final int connectMs;
  final int firstEventMs;
  final int idleMs;
  final int totalMs;

  TimeoutPolicy merge(TimeoutPolicy? override) => override == null
      ? this
      : TimeoutPolicy(
          connectMs: override.connectMs > 0 ? override.connectMs : connectMs,
          firstEventMs:
              override.firstEventMs > 0 ? override.firstEventMs : firstEventMs,
          idleMs: override.idleMs > 0 ? override.idleMs : idleMs,
          totalMs: override.totalMs > 0 ? override.totalMs : totalMs,
        );

  Map<String, dynamic> toJson() => {
        'connectMs': connectMs,
        'firstEventMs': firstEventMs,
        'idleMs': idleMs,
        'totalMs': totalMs,
      };

  static TimeoutPolicy fromJson(Object? raw, {bool partial = false}) {
    final base = partial ? const TimeoutPolicy.override() : const TimeoutPolicy();
    if (raw is! Map) return base;
    int pick(String field, int fallback, int min, int max) {
      final v = _finite(raw[field]);
      if (v == null) return fallback;
      if (v <= 0 && (partial || field == 'totalMs')) return 0;
      return v.clamp(min, max).toInt();
    }

    return TimeoutPolicy(
      connectMs: pick('connectMs', base.connectMs, 3000, 120000),
      firstEventMs: pick('firstEventMs', base.firstEventMs, 5000, 600000),
      idleMs: pick('idleMs', base.idleMs, 5000, 600000),
      totalMs: pick('totalMs', base.totalMs, 15000, 3600000),
    );
  }
}

/// Automatic HTTP retry configuration across key-pool rounds.
class RetryPolicy {
  const RetryPolicy({
    this.maxRetries = 2,
    this.retryIntervalMs = 1500,
    this.respectRetryAfter = true,
  });

  /// Number of extra rounds after the initial pass (0 = try each key once).
  final int maxRetries;

  /// Fixed delay between rounds when all keys fail with retryable errors.
  final int retryIntervalMs;

  /// Honor HTTP Retry-After headers up to 30s when present.
  final bool respectRetryAfter;

  RetryPolicy copyWith({
    int? maxRetries,
    int? retryIntervalMs,
    bool? respectRetryAfter,
  }) =>
      RetryPolicy(
        maxRetries: (maxRetries ?? this.maxRetries).clamp(0, 10),
        retryIntervalMs:
            (retryIntervalMs ?? this.retryIntervalMs).clamp(0, 30000),
        respectRetryAfter: respectRetryAfter ?? this.respectRetryAfter,
      );

  Map<String, dynamic> toJson() => {
        'maxRetries': maxRetries,
        'retryIntervalMs': retryIntervalMs,
        'respectRetryAfter': respectRetryAfter,
      };

  static RetryPolicy fromJson(Object? raw) {
    if (raw is! Map) return const RetryPolicy();
    return RetryPolicy(
      maxRetries: (_finite(raw['maxRetries'])?.toInt() ?? 2).clamp(0, 10),
      retryIntervalMs:
          (_finite(raw['retryIntervalMs'])?.toInt() ?? 1500).clamp(0, 30000),
      respectRetryAfter: raw['respectRetryAfter'] is bool
          ? raw['respectRetryAfter'] as bool
          : true,
    );
  }
}

class ModelCaps {
  const ModelCaps({this.vision = false, this.video = false, this.pdf = false});

  final bool vision;
  final bool video;
  final bool pdf;

  bool get any => vision || video || pdf;

  ModelCaps operator |(ModelCaps other) => ModelCaps(
        vision: vision || other.vision,
        video: video || other.video,
        pdf: pdf || other.pdf,
      );
}

class ModelEntry {
  const ModelEntry({
    required this.id,
    this.name = '',
    this.protocolOverride,
    this.contextWindow = 0,
    this.maxOutput = 0,
    this.vision = false,
    bool? pdf,
    bool catalogPdf = false,
    this.video = false,
    this.reasoning = false,
    this.tools = true,
    this.streaming = true,
    this.textToImage = false,
    this.source = ModelSource.manual,
  })  : pdfOverride = pdf,
        pdf = pdf ?? catalogPdf;

  static const _keep = Object();

  final String id;
  final String name;

  /// Optional per-model protocol override for multi-protocol aggregators.
  final ApiProtocol? protocolOverride;
  final int contextWindow;
  final int maxOutput;
  final bool vision;
  final bool pdf;

  /// Only an explicit user choice belongs in preferences and backups.
  /// An absent key follows the current catalog, including capability removals.
  final bool? pdfOverride;
  final bool video;
  final bool reasoning;
  final bool tools;
  final bool streaming;
  final bool textToImage;
  final ModelSource source;

  String get displayName => name.trim().isNotEmpty ? name.trim() : id;

  ModelEntry copyWith({
    String? name,
    Object? protocolOverride = _keep,
    int? contextWindow,
    int? maxOutput,
    bool? vision,
    bool? pdf,
    bool? catalogPdf,
    bool? video,
    bool? reasoning,
    bool? tools,
    bool? streaming,
    bool? textToImage,
    ModelSource? source,
  }) =>
      ModelEntry(
        id: id,
        name: name ?? this.name,
        protocolOverride: identical(protocolOverride, _keep)
            ? this.protocolOverride
            : protocolOverride as ApiProtocol?,
        contextWindow: contextWindow ?? this.contextWindow,
        maxOutput: maxOutput ?? this.maxOutput,
        vision: vision ?? this.vision,
        pdf: pdf ?? pdfOverride,
        catalogPdf: catalogPdf ?? this.pdf,
        video: video ?? this.video,
        reasoning: reasoning ?? this.reasoning,
        tools: tools ?? this.tools,
        streaming: streaming ?? this.streaming,
        textToImage: textToImage ?? this.textToImage,
        source: source ?? this.source,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        if (name.isNotEmpty && name != id) 'name': name,
        if (protocolOverride != null) 'protocol': protocolWire(protocolOverride!),
        if (contextWindow > 0) 'contextWindow': contextWindow,
        if (maxOutput > 0) 'maxOutput': maxOutput,
        if (vision) 'vision': true,
        if (pdfOverride != null) 'pdf': pdfOverride,
        if (video) 'video': true,
        if (reasoning) 'reasoning': true,
        if (!tools) 'tools': false,
        if (!streaming) 'streaming': false,
        if (textToImage) 'textToImage': true,
        'source': modelSourceWire(source),
      };

  static ModelEntry fromJson(Map<String, dynamic> j) => ModelEntry(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        protocolOverride: j['protocol'] is String
            ? protocolOf(j['protocol'] as String)
            : null,
        contextWindow: (j['contextWindow'] as num?)?.toInt() ?? 0,
        maxOutput: (j['maxOutput'] as num?)?.toInt() ?? 0,
        vision: j['vision'] as bool? ?? false,
        pdf: j['pdf'] as bool?,
        video: j['video'] as bool? ?? false,
        reasoning: j['reasoning'] as bool? ?? false,
        tools: j['tools'] is bool ? j['tools'] as bool : true,
        streaming: j['streaming'] is bool ? j['streaming'] as bool : true,
        textToImage: j['textToImage'] as bool? ?? false,
        source: modelSourceOf(j['source'] as String? ?? 'manual'),
      );
}

class ApiKeyEntry {
  const ApiKeyEntry({
    required this.id,
    this.label = '',
    required this.secret,
    this.enabled = true,
  });

  final String id;
  final String label;
  final String secret;
  final bool enabled;

  ApiKeyEntry copyWith({String? label, String? secret, bool? enabled}) =>
      ApiKeyEntry(
        id: id,
        label: label ?? this.label,
        secret: secret ?? this.secret,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson({bool includeId = true}) => {
        if (includeId) 'id': id,
        'label': label,
        'secret': secret,
        'enabled': enabled,
      };

  static ApiKeyEntry? fromJson(
    Object? raw, {
    required String fallbackId,
    bool keepId = true,
  }) {
    if (raw is! Map || raw['secret'] is! String) return null;
    final secret = (raw['secret'] as String).trim();
    if (secret.isEmpty) return null;
    final storedId = raw['id'];
    return ApiKeyEntry(
      id: keepId && storedId is String && storedId.isNotEmpty
          ? storedId
          : fallbackId,
      label: raw['label'] is String ? (raw['label'] as String).trim() : '',
      secret: secret,
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : true,
    );
  }
}

class HttpEndpoint {
  const HttpEndpoint({
    this.name = 'Speech',
    this.protocol = ApiProtocol.openaiChat,
    this.baseUrl = '',
    this.speechPath = '/audio/speech',
    this.authMode = AuthMode.bearer,
    this.authHeader = '',
    this.authPrefix = '',
    this.userAgent = '',
    this.headers = const {},
    this.compat = ProviderCompat.defaults,
    this.timeout,
  });
  final String name;
  final ApiProtocol protocol;
  final String baseUrl;
  final String speechPath;
  final AuthMode authMode;
  final String authHeader;
  final String authPrefix;
  final String userAgent;
  final Map<String, String> headers;
  final ProviderCompat compat;
  final TimeoutPolicy? timeout;
}

/// Modern AI gateway provider configuration.
class Provider extends HttpEndpoint {
  const Provider({
    required this.id,
    super.name,
    super.protocol,
    super.baseUrl,
    this.chatPath = '',
    this.modelsPath = '/models',
    this.imagesPath = '/images/generations',
    super.speechPath,
    super.authMode,
    super.authHeader,
    super.authPrefix,
    super.userAgent,
    super.headers,
    this.extraBody = const {},
    super.compat,
    super.timeout,
    this.models = const [],
    this.modelsFetchedAt = 0,
    this.modelsSource = ModelSource.none,
    this.builtIn = false,
    this.relay = false,
    this.enabled = true,
  });

  static const _keep = Object();

  final String id;
  final String chatPath;
  final String modelsPath;
  final String imagesPath;
  final Map<String, dynamic> extraBody;
  final List<ModelEntry> models;
  final int modelsFetchedAt;
  final ModelSource modelsSource;
  final bool builtIn;
  final bool relay;
  final bool enabled;

  Provider copyWith({
    String? id,
    String? name,
    ApiProtocol? protocol,
    String? baseUrl,
    String? chatPath,
    String? modelsPath,
    String? imagesPath,
    String? speechPath,
    AuthMode? authMode,
    String? authHeader,
    String? authPrefix,
    String? userAgent,
    Map<String, String>? headers,
    Map<String, dynamic>? extraBody,
    ProviderCompat? compat,
    Object? timeout = _keep,
    List<ModelEntry>? models,
    int? modelsFetchedAt,
    ModelSource? modelsSource,
    bool? builtIn,
    bool? relay,
    bool? enabled,
  }) =>
      Provider(
        id: id ?? this.id,
        name: name ?? this.name,
        protocol: protocol ?? this.protocol,
        baseUrl: baseUrl ?? this.baseUrl,
        chatPath: chatPath ?? this.chatPath,
        modelsPath: modelsPath ?? this.modelsPath,
        imagesPath: imagesPath ?? this.imagesPath,
        speechPath: speechPath ?? this.speechPath,
        authMode: authMode ?? this.authMode,
        authHeader: authHeader ?? this.authHeader,
        authPrefix: authPrefix ?? this.authPrefix,
        userAgent: userAgent ?? this.userAgent,
        headers: headers ?? Map<String, String>.from(this.headers),
        extraBody: extraBody ?? Map<String, dynamic>.from(this.extraBody),
        compat: compat ?? this.compat,
        timeout: identical(timeout, _keep)
            ? this.timeout
            : timeout as TimeoutPolicy?,
        models: models ?? List<ModelEntry>.from(this.models),
        modelsFetchedAt: modelsFetchedAt ?? this.modelsFetchedAt,
        modelsSource: modelsSource ?? this.modelsSource,
        builtIn: builtIn ?? this.builtIn,
        relay: relay ?? this.relay,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'protocol': protocolWire(protocol),
        'baseUrl': baseUrl,
        if (chatPath.isNotEmpty) 'chatPath': chatPath,
        'modelsPath': modelsPath,
        'imagesPath': imagesPath,
        'speechPath': speechPath,
        'authMode': authModeWire(authMode),
        if (authHeader.isNotEmpty) 'authHeader': authHeader,
        if (authPrefix.isNotEmpty) 'authPrefix': authPrefix,
        if (userAgent.isNotEmpty) 'userAgent': userAgent,
        if (headers.isNotEmpty) 'headers': headers,
        if (extraBody.isNotEmpty) 'extraBody': extraBody,
        'compat': compat.toJson(),
        if (timeout != null) 'timeout': timeout!.toJson(),
        'models': models.map((m) => m.toJson()).toList(),
        if (modelsFetchedAt > 0) 'modelsFetchedAt': modelsFetchedAt,
        if (modelsSource != ModelSource.none)
          'modelsSource': modelSourceWire(modelsSource),
        if (builtIn) 'builtIn': true,
        if (relay) 'relay': true,
        'enabled': enabled,
      };

  static Provider fromJson(Map<String, dynamic> j) => Provider(
        id: j['id'] as String,
        name: j['name'] as String? ?? j['id'] as String,
        protocol: protocolOf(j['protocol'] as String?),
        baseUrl: j['baseUrl'] as String? ?? '',
        chatPath: j['chatPath'] as String? ?? '',
        modelsPath: j['modelsPath'] as String? ?? '/models',
        imagesPath: j['imagesPath'] as String? ?? '/images/generations',
        speechPath: j['speechPath'] as String? ?? '/audio/speech',
        authMode: authModeOf(j['authMode'] as String?),
        authHeader: j['authHeader'] as String? ?? '',
        authPrefix: j['authPrefix'] as String? ?? '',
        userAgent: j['userAgent'] as String? ?? '',
        headers: _stringMap(j['headers']),
        extraBody: _jsonMap(j['extraBody']),
        compat: ProviderCompat.fromJson(j['compat']),
        timeout: j['timeout'] is Map
            ? TimeoutPolicy.fromJson(j['timeout'], partial: true)
            : null,
        models: [
          for (final item in (j['models'] as List?) ?? const [])
            if (item is Map && (item['id'] as String? ?? '').trim().isNotEmpty)
              ModelEntry.fromJson(item.cast<String, dynamic>()),
        ],
        modelsFetchedAt: (j['modelsFetchedAt'] as num?)?.toInt() ?? 0,
        modelsSource: modelSourceOf(j['modelsSource'] as String?),
        builtIn: j['builtIn'] as bool? ?? false,
        relay: j['relay'] as bool? ?? false,
        enabled: j['enabled'] is bool ? j['enabled'] as bool : true,
      );
}

/// Weighted model pool entry (replaces legacy fallback chain node).
class PoolEntry {
  const PoolEntry({
    required this.id,
    required this.providerId,
    required this.modelId,
    this.weight = 10,
    this.enabled = true,
    this.params = ModelParams.none,
  });

  final String id;
  final String providerId;
  final String modelId;
  final int weight;
  final bool enabled;
  final ModelParams params;

  PoolEntry copyWith({
    String? id,
    String? providerId,
    String? modelId,
    int? weight,
    bool? enabled,
    ModelParams? params,
  }) =>
      PoolEntry(
        id: id ?? this.id,
        providerId: providerId ?? this.providerId,
        modelId: modelId ?? this.modelId,
        weight: (weight ?? this.weight).clamp(1, 1000),
        enabled: enabled ?? this.enabled,
        params: params ?? this.params,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'providerId': providerId,
        'modelId': modelId,
        'weight': weight,
        'enabled': enabled,
        'params': params.toJson(),
      };

  static PoolEntry fromJson(Map<String, dynamic> j) => PoolEntry(
        id: j['id'] as String,
        providerId: j['providerId'] as String,
        modelId: j['modelId'] as String,
        weight: ((j['weight'] as num?)?.toInt() ?? 10).clamp(1, 1000),
        enabled: j['enabled'] is bool ? j['enabled'] as bool : true,
        params: ModelParams.fromJson(j['params']),
      );
}

/// Pure AI gateway configuration (no UI pacing, markdown, compaction, or image prefs).
class AiGatewaySettings {
  static const schemaVersion = 1;

  const AiGatewaySettings({
    required this.providers,
    this.pool = const [],
    this.stickyRouting = true,
    this.retry = const RetryPolicy(),
    this.timeout = const TimeoutPolicy(),
    this.defaultTemperature = 1.0,
    this.defaultMaxOutput = 0,
    this.userAgent = '',
    this.globalHeaders = const {},
    this.requestLogEnabled = true,
  });

  final List<Provider> providers;
  final List<PoolEntry> pool;
  final bool stickyRouting;
  final RetryPolicy retry;
  final TimeoutPolicy timeout;
  final double defaultTemperature;
  final int defaultMaxOutput;
  final String userAgent;
  final Map<String, String> globalHeaders;
  final bool requestLogEnabled;

  AiGatewaySettings copyWith({
    List<Provider>? providers,
    List<PoolEntry>? pool,
    bool? stickyRouting,
    RetryPolicy? retry,
    TimeoutPolicy? timeout,
    double? defaultTemperature,
    int? defaultMaxOutput,
    String? userAgent,
    Map<String, String>? globalHeaders,
    bool? requestLogEnabled,
  }) =>
      AiGatewaySettings(
        providers: providers ?? this.providers,
        pool: pool ?? this.pool,
        stickyRouting: stickyRouting ?? this.stickyRouting,
        retry: retry ?? this.retry,
        timeout: timeout ?? this.timeout,
        defaultTemperature: defaultTemperature ?? this.defaultTemperature,
        defaultMaxOutput: defaultMaxOutput ?? this.defaultMaxOutput,
        userAgent: userAgent ?? this.userAgent,
        globalHeaders: globalHeaders ?? this.globalHeaders,
        requestLogEnabled: requestLogEnabled ?? this.requestLogEnabled,
      );

  Map<String, dynamic> toJson() => {
        'v': schemaVersion,
        'providers': providers.map((p) => p.toJson()).toList(),
        'pool': pool.map((e) => e.toJson()).toList(),
        'stickyRouting': stickyRouting,
        'retry': retry.toJson(),
        'timeout': timeout.toJson(),
        'defaultTemperature': defaultTemperature,
        'defaultMaxOutput': defaultMaxOutput,
        if (userAgent.isNotEmpty) 'userAgent': userAgent,
        if (globalHeaders.isNotEmpty) 'globalHeaders': globalHeaders,
        'requestLogEnabled': requestLogEnabled,
      };

  static AiGatewaySettings fromJson(Object? raw) {
    final base = defaultGatewaySettings();
    if (raw is! Map) return base;
    final j = raw.cast<String, dynamic>();
    final providers = <Provider>[
      if (j['providers'] is List)
        for (final item in j['providers'] as List)
          if (item is Map && (item['id'] as String? ?? '').trim().isNotEmpty)
            Provider.fromJson(item.cast<String, dynamic>()),
    ];
    final effectiveProviders = providers.isEmpty ? base.providers : providers;
    final providerIds = effectiveProviders.map((p) => p.id).toSet();
    final pool = <PoolEntry>[
      if (j['pool'] is List)
        for (final item in j['pool'] as List)
          if (item is Map &&
              providerIds.contains(item['providerId']) &&
              (item['modelId'] as String? ?? '').trim().isNotEmpty)
            PoolEntry.fromJson(item.cast<String, dynamic>()),
    ];
    return AiGatewaySettings(
      providers: effectiveProviders,
      pool: pool,
      stickyRouting:
          j['stickyRouting'] is bool ? j['stickyRouting'] as bool : true,
      retry: RetryPolicy.fromJson(j['retry']),
      timeout: TimeoutPolicy.fromJson(j['timeout']),
      defaultTemperature:
          (_finite(j['defaultTemperature'])?.toDouble() ?? 1.0).clamp(0, 2),
      defaultMaxOutput:
          (_finite(j['defaultMaxOutput'])?.toInt() ?? 0).clamp(0, 2147483647),
      userAgent: j['userAgent'] as String? ?? '',
      globalHeaders: _stringMap(j['globalHeaders']),
      requestLogEnabled: j['requestLogEnabled'] is bool
          ? j['requestLogEnabled'] as bool
          : true,
    );
  }
}

/// Built-in free community relay (preserved per requirement).
const relayProviderId = 'relay';
const relayPublicKey = 'public';
const unknownContext = 0;

Provider buildRelayProvider() => const Provider(
      id: relayProviderId,
      name: 'Object2 Relay',
      protocol: ApiProtocol.openaiChat,
      baseUrl: 'https://relay.x0.fan/v1',
      builtIn: true,
      relay: true,
    );

List<Provider> seedProviders() => [buildRelayProvider()];

AiGatewaySettings defaultGatewaySettings() =>
    AiGatewaySettings(providers: seedProviders());

/// Presets offered when adding a new modern provider.
class ProviderTemplate {
  const ProviderTemplate({
    required this.key,
    required this.name,
    required this.subtitle,
    required this.protocol,
    required this.baseUrl,
    this.authMode = AuthMode.bearer,
    this.compat = ProviderCompat.defaults,
  });

  final String key;
  final String name;
  final String subtitle;
  final ApiProtocol protocol;
  final String baseUrl;
  final AuthMode authMode;
  final ProviderCompat compat;

  Provider instantiate(String id) => Provider(
        id: id,
        name: name,
        protocol: protocol,
        baseUrl: baseUrl,
        authMode: authMode,
        compat: compat,
      );
}

const providerTemplates = <ProviderTemplate>[
  ProviderTemplate(
    key: 'openai',
    name: 'OpenAI (Responses)',
    subtitle: 'api.openai.com/v1 · Responses API',
    protocol: ApiProtocol.openaiResponses,
    baseUrl: 'https://api.openai.com/v1',
    compat: ProviderCompat(
      instructionRole: InstructionRole.developer,
      suppressReasoningSampling: true,
      promptCacheKey: true,
      maxTokensField: MaxTokensField.maxCompletionTokens,
      reasoningStyle: ReasoningStyle.openaiEffort,
      streamUsage: true,
      promptCache: true,
    ),
  ),
  ProviderTemplate(
    key: 'openai-chat',
    name: 'OpenAI (Chat)',
    subtitle: 'api.openai.com/v1 · Chat Completions',
    protocol: ApiProtocol.openaiChat,
    baseUrl: 'https://api.openai.com/v1',
    compat: ProviderCompat(
      instructionRole: InstructionRole.developer,
      suppressReasoningSampling: true,
      promptCacheKey: true,
      maxTokensField: MaxTokensField.maxCompletionTokens,
      reasoningStyle: ReasoningStyle.openaiEffort,
      streamUsage: true,
      promptCache: true,
    ),
  ),
  ProviderTemplate(
    key: 'anthropic',
    name: 'Anthropic Claude',
    subtitle: 'api.anthropic.com/v1 · Messages API',
    protocol: ApiProtocol.anthropic,
    baseUrl: 'https://api.anthropic.com/v1',
    authMode: AuthMode.xApiKey,
    compat: ProviderCompat(
      reasoningStyle: ReasoningStyle.auto,
      promptCache: true,
    ),
  ),
  ProviderTemplate(
    key: 'deepseek',
    name: 'DeepSeek',
    subtitle: 'api.deepseek.com/v1 · Chat Completions',
    protocol: ApiProtocol.openaiChat,
    baseUrl: 'https://api.deepseek.com/v1',
    compat: ProviderCompat(
      instructionRole: InstructionRole.system,
      maxTokensField: MaxTokensField.maxTokens,
      reasoningStyle: ReasoningStyle.deepseekThinking,
      streamUsage: true,
      promptCache: true,
    ),
  ),
  ProviderTemplate(
    key: 'openrouter',
    name: 'OpenRouter',
    subtitle: 'openrouter.ai/api/v1 · Aggregator',
    protocol: ApiProtocol.openaiChat,
    baseUrl: 'https://openrouter.ai/api/v1',
    compat: ProviderCompat(
      instructionRole: InstructionRole.system,
      maxTokensField: MaxTokensField.maxTokens,
      reasoningStyle: ReasoningStyle.openrouterReasoning,
      streamUsage: true,
      promptCache: true,
      sessionHeader: 'x-session-id',
    ),
  ),
  ProviderTemplate(
    key: 'siliconflow',
    name: 'SiliconFlow',
    subtitle: 'api.siliconflow.cn/v1 · OpenAI Chat',
    protocol: ApiProtocol.openaiChat,
    baseUrl: 'https://api.siliconflow.cn/v1',
  ),
  ProviderTemplate(
    key: 'custom-chat',
    name: 'Custom OpenAI Compatible',
    subtitle: 'New API / One API / vLLM / Ollama / Proxy',
    protocol: ApiProtocol.openaiChat,
    baseUrl: '',
  ),
  ProviderTemplate(
    key: 'custom-anthropic',
    name: 'Custom Claude Gateway',
    subtitle: 'Anthropic Messages proxy',
    protocol: ApiProtocol.anthropic,
    baseUrl: '',
    authMode: AuthMode.xApiKey,
  ),
];

// ------------------------------------------------------------------ helpers

Provider? findProvider(AiGatewaySettings settings, String providerId) {
  for (final p in settings.providers) {
    if (p.id == providerId) return p;
  }
  return null;
}

ModelEntry? findModel(
  AiGatewaySettings settings,
  String providerId,
  String modelId,
) {
  final p = findProvider(settings, providerId);
  if (p == null) return null;
  for (final m in p.models) {
    if (m.id == modelId) return m;
  }
  return null;
}

ApiProtocol resolveProtocol(Provider provider, ModelEntry? model) =>
    model?.protocolOverride ?? provider.protocol;

String chatPathFor(Provider provider, {ApiProtocol? protocol}) {
  final effective = protocol ?? provider.protocol;
  final custom = provider.chatPath.trim();
  if (custom.isEmpty) return defaultChatPath(effective);
  // If a single model overrides the provider's default protocol, use that protocol's endpoint.
  if (protocol != null && protocol != provider.protocol) {
    return defaultChatPath(effective);
  }
  return custom;
}

int contextWindowOf(
  AiGatewaySettings settings,
  String providerId,
  String modelId,
) =>
    findModel(settings, providerId, modelId)?.contextWindow ?? unknownContext;

ModelCaps capsOf(
  AiGatewaySettings settings,
  String providerId,
  String modelId,
) {
  final model = findModel(settings, providerId, modelId);
  if (model == null) return const ModelCaps();
  final provider = findProvider(settings, providerId);
  final enriched = enrich(
    model,
    providerId,
    crossProvider: !(provider?.relay ?? false),
  );
  const pdfProtocols = {
    ApiProtocol.anthropic,
    ApiProtocol.openaiResponses,
    ApiProtocol.openaiChat,
  };
  final pdf = enriched.pdf &&
      provider != null &&
      pdfProtocols.contains(resolveProtocol(provider, model));
  return ModelCaps(vision: enriched.vision, pdf: pdf);
}

List<PoolEntry> activePool(AiGatewaySettings settings) => [
      for (final e in settings.pool)
        if (e.enabled && findProvider(settings, e.providerId)?.enabled == true)
          e,
    ];

bool poolReady(AiGatewaySettings settings) => activePool(settings).isNotEmpty;

ModelCaps poolCaps(AiGatewaySettings settings, List<PoolEntry> entries) {
  var caps = const ModelCaps();
  for (final entry in entries) {
    if (entry.enabled &&
        findProvider(settings, entry.providerId)?.enabled == true) {
      caps = caps | capsOf(settings, entry.providerId, entry.modelId);
    }
  }
  return caps;
}

String modelDisplayLabel(
  AiGatewaySettings settings,
  String providerId,
  String modelId,
  String Function() autoLabel,
) {
  final p = findProvider(settings, providerId);
  if (modelId == 'auto' && (p?.relay ?? false)) return autoLabel();
  final m = findModel(settings, providerId, modelId);
  return m?.displayName ?? modelId;
}

final _schemeRe = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false);
final _trailingSlashes = RegExp(r'/+$');
final _endpointSuffix = RegExp(r'/(?:chat/completions|responses|messages|models)$');

String _withScheme(String raw) {
  if (_schemeRe.hasMatch(raw) || raw.isEmpty) return raw;
  return raw.startsWith('//') ? 'https:$raw' : 'https://$raw';
}

String normalizeBaseUrl(String raw) {
  final url = _withScheme(raw.trim());
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasAuthority) {
    return url.replaceFirst(_trailingSlashes, '');
  }
  final path = uri.path
      .replaceFirst(_trailingSlashes, '')
      .replaceFirst(_endpointSuffix, '');
  return uri.replace(path: path.replaceFirst(_trailingSlashes, '')).toString();
}

ApiProtocol guessProtocol(String baseUrl) {
  final uri = Uri.tryParse(_withScheme(baseUrl.trim()));
  final host = (uri?.host ?? '').toLowerCase();
  if (host == 'anthropic.com' || host.endsWith('.anthropic.com')) {
    return ApiProtocol.anthropic;
  }
  if (uri?.path.replaceFirst(_trailingSlashes, '').endsWith('/responses') ??
      false) {
    return ApiProtocol.openaiResponses;
  }
  return ApiProtocol.openaiChat;
}

/// Deep merges [override] into [base] without mutating [base].
Map<String, dynamic> deepMergeJson(
  Map<String, dynamic> base,
  Map<String, dynamic> override,
) {
  if (override.isEmpty) return base;
  final out = Map<String, dynamic>.from(base);
  override.forEach((key, value) {
    final existing = out[key];
    if (existing is Map && value is Map) {
      out[key] = deepMergeJson(
        existing.cast<String, dynamic>(),
        value.cast<String, dynamic>(),
      );
    } else {
      out[key] = value;
    }
  });
  return out;
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, String>{};
  raw.forEach((k, v) {
    final key = '$k'.trim();
    if (key.isNotEmpty) out[key] = '$v';
  });
  return out;
}

Map<String, dynamic> _jsonMap(Object? raw) {
  if (raw is! Map) return const {};
  return raw.cast<String, dynamic>();
}

num? _finite(Object? value) => value is num && value.isFinite ? value : null;

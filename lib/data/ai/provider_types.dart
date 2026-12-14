import 'model_params.dart';

// provider kind decides both the auth style and the request shape
enum ProviderKind { openaiChat, openaiResponses, anthropic }

ProviderKind providerKindOf(String raw) => switch (raw) {
      'openai-chat' => ProviderKind.openaiChat,
      'openai-responses' => ProviderKind.openaiResponses,
      'anthropic' => ProviderKind.anthropic,
      // Gemini is no longer a native Paradise protocol. Old settings and backups
      // are read as an OpenAI-compatible endpoint instead of failing to load.
      'gemini' || 'google-generative-ai' => ProviderKind.openaiChat,
      _ => ProviderKind.openaiChat,
    };

String kindWire(ProviderKind k) => switch (k) {
      ProviderKind.openaiChat => 'openai-chat',
      ProviderKind.openaiResponses => 'openai-responses',
      ProviderKind.anthropic => 'anthropic',
    };

String providerKindLabel(ProviderKind k) => switch (k) {
      ProviderKind.openaiChat => 'OpenAI compatible (Chat Completions)',
      ProviderKind.openaiResponses => 'OpenAI Responses',
      ProviderKind.anthropic => 'Anthropic',
    };

enum AuthStyle { bearer, xApiKey, queryKey }

AuthStyle authStyleOf(String raw) => switch (raw) {
      'x-api-key' => AuthStyle.xApiKey,
      'query-key' => AuthStyle.queryKey,
      // The removed native Gemini transport used x-goog-api-key. Its
      // OpenAI-compatible replacement takes a normal bearer token.
      'x-goog-api-key' => AuthStyle.bearer,
      _ => AuthStyle.bearer,
    };

String authWire(AuthStyle a) => switch (a) {
      AuthStyle.bearer => 'bearer',
      AuthStyle.xApiKey => 'x-api-key',
      AuthStyle.queryKey => 'query-key',
    };

/// Which engine speaks a reply out loud.
///
/// [system] is the phone's own text to speech, which works offline, costs
/// nothing and needs no key, but can only use the voices the device ships.
/// [api] is any OpenAI compatible `/audio/speech` endpoint, which is the one
/// that can carry a cloned or character voice, at the price of a request per
/// line and a key on the provider.
enum TtsEngine { system, api }

TtsEngine ttsEngineOf(String raw) => switch (raw) {
      'api' => TtsEngine.api,
      _ => TtsEngine.system,
    };

String ttsEngineWire(TtsEngine e) => switch (e) {
      TtsEngine.system => 'system',
      TtsEngine.api => 'api',
    };
enum ModelSource { api, catalog, manual, none }

ModelSource modelSourceOf(String raw) => switch (raw) {
      'api' => ModelSource.api,
      'catalog' => ModelSource.catalog,
      'manual' => ModelSource.manual,
      _ => ModelSource.none,
    };

String sourceWire(ModelSource s) => switch (s) {
      ModelSource.api => 'api',
      ModelSource.catalog => 'catalog',
      ModelSource.manual => 'manual',
      ModelSource.none => 'none',
    };

class KeyValue {
  const KeyValue(this.key, this.value);
  final String key;
  final String value;

  KeyValue copyWith({String? key, String? value}) => KeyValue(key ?? this.key, value ?? this.value);

  Map<String, dynamic> toJson() => {'key': key, 'value': value};

  static KeyValue fromJson(Map<String, dynamic> j) => KeyValue(j['key'] as String? ?? '', j['value'] as String? ?? '');
}

class ModelMeta {
  const ModelMeta({
    required this.id,
    required this.name,
    required this.contextWindow,
    required this.maxOutput,
    required this.vision,
    required this.textToImage,
    required this.reasoning,
    required this.source,
    this.video = false,
  });

  final String id;
  final String name;
  final int contextWindow;
  final int maxOutput;
  final bool vision;
  final bool textToImage;
  final bool reasoning;

  /// video input is tracked separately from [vision]: several vision models
  /// accept images only, and guessing video support from image support would
  /// hand the adapter a part the endpoint rejects
  final bool video;
  final ModelSource source;

  ModelMeta copyWith({String? name, int? contextWindow, int? maxOutput, bool? vision, bool? textToImage, bool? reasoning, ModelSource? source, bool? video}) => ModelMeta(
        id: id,
        name: name ?? this.name,
        contextWindow: contextWindow ?? this.contextWindow,
        maxOutput: maxOutput ?? this.maxOutput,
        vision: vision ?? this.vision,
        textToImage: textToImage ?? this.textToImage,
        reasoning: reasoning ?? this.reasoning,
        source: source ?? this.source,
        video: video ?? this.video,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'c': contextWindow,
        'max': maxOutput,
        'vision': vision,
        't2i': textToImage,
        'r': reasoning,
        'source': sourceWire(source),
        if (video) 'video': true,
      };

  static ModelMeta fromJson(Map<String, dynamic> j) => ModelMeta(
        id: j['id'] as String,
        name: j['name'] as String? ?? j['id'] as String,
        contextWindow: (j['c'] as num?)?.toInt() ?? 0,
        maxOutput: (j['max'] as num?)?.toInt() ?? 0,
        vision: j['vision'] as bool? ?? false,
        textToImage: j['t2i'] as bool? ?? false,
        reasoning: j['r'] as bool? ?? false,
        source: modelSourceOf(j['source'] as String? ?? 'manual'),
        video: j['video'] as bool? ?? false,
      );
}

ModelMeta emptyModel(String id, [String? name]) => ModelMeta(
      id: id,
      name: name ?? id,
      contextWindow: 0,
      maxOutput: 0,
      vision: false,
      textToImage: false,
      reasoning: false,
      source: ModelSource.manual,
    );

/// Input modalities the model in front of a chain accepts. A chain can mix
/// models with different abilities, so the picker asks for the union across
/// its enabled nodes rather than trusting one entry.
class ModelCaps {
  const ModelCaps({this.vision = false, this.video = false});
  final bool vision;
  final bool video;

  bool get any => vision || video;

  ModelCaps operator |(ModelCaps other) => ModelCaps(
        vision: vision || other.vision,
        video: video || other.video,
      );
}

class Provider {
  Provider({
    required this.id,
    required this.name,
    required this.kind,
    required this.baseUrl,
    required this.apiKeyRef,
    required this.modelsPath,
    required this.chatPath,
    required this.imagesPath,
    required this.speechPath,
    required this.authStyle,
    required this.extraHeaders,
    required this.extraBody,
    required this.models,
    required this.modelsFetchedAt,
    required this.modelsSource,
    required this.builtIn,
    this.sessionHeader = '',
    this.userAgent = '',
    this.relay = false,
    this.enabled = true,
    this.net,
  });

  factory Provider.defaults({
    required String id,
    required String name,
    ProviderKind kind = ProviderKind.openaiChat,
    String baseUrl = '',
    String? apiKeyRef,
    String? modelsPath,
    String? chatPath,
    String? imagesPath,
    String? speechPath,
    AuthStyle authStyle = AuthStyle.bearer,
    String sessionHeader = '',
    String userAgent = '',
    bool builtIn = false,
    bool relay = false,
    List<ModelMeta> models = const [],
    bool enabled = true,
    NetPolicy? net,
  }) =>
      Provider(
        id: id,
        name: name,
        kind: kind,
        baseUrl: baseUrl,
        apiKeyRef: apiKeyRef ?? id,
        modelsPath: modelsPath ?? '/models',
        chatPath: chatPath ?? '/chat/completions',
        imagesPath: imagesPath ?? '/images/generations',
        speechPath: speechPath ?? '/audio/speech',
        authStyle: authStyle,
        sessionHeader: sessionHeader,
        userAgent: userAgent,
        extraHeaders: const [],
        extraBody: const [],
        models: models,
        modelsFetchedAt: 0,
        modelsSource: ModelSource.none,
        builtIn: builtIn,
        relay: relay,
        enabled: enabled,
        net: net,
      );

  final String id;
  String name;
  ProviderKind kind;
  String baseUrl;
  // the secret never lives on the provider, this only names where to look
  final String apiKeyRef;
  String modelsPath;
  String chatPath;
  /// Where an OpenAI compatible image request goes. Defaults to
  /// `/images/generations`; a gateway that re-homes the path overrides it
  /// per provider rather than making every caller carry a url.
  String imagesPath;
  /// Where an OpenAI compatible speech request goes. Defaults to
  /// `/audio/speech`, same override rule as the image path.
  String speechPath;
  AuthStyle authStyle;

  /// Header some gateways use to pin a conversation to one backend. The app
  /// fills the value with a stable per chat id, this only names the header.
  String sessionHeader;

  /// User-Agent for this provider alone. Empty falls back to the global
  /// setting, then to a User-Agent in either header list, then to the default.
  String userAgent;
  /// True when this provider fronts a blind-test relay whose model ids are its
  /// own (`auto` among them). Those ids are never matched against the
  /// cross-provider catalog fallback, so `auto` cannot inherit OpenRouter's
  /// 2M context window by token accident, and the display layer can rename
  /// them (auto shows as a localized "Auto model").
  bool relay;
  List<KeyValue> extraHeaders;
  List<KeyValue> extraBody;
  List<ModelMeta> models;
  int modelsFetchedAt;
  ModelSource modelsSource;
  bool builtIn;
  bool enabled;
  NetPolicy? net;

  Provider copy({String? id, bool? builtIn}) => Provider(
        id: id ?? this.id,
        name: name,
        kind: kind,
        baseUrl: baseUrl,
        apiKeyRef: id ?? apiKeyRef,
        modelsPath: modelsPath,
        chatPath: chatPath,
        imagesPath: imagesPath,
        speechPath: speechPath,
        authStyle: authStyle,
        sessionHeader: sessionHeader,
        userAgent: userAgent,
        extraHeaders: [...extraHeaders],
        extraBody: [...extraBody],
        models: [...models],
        modelsFetchedAt: modelsFetchedAt,
        modelsSource: modelsSource,
        builtIn: builtIn ?? this.builtIn,
        relay: relay,
        enabled: enabled,
        net: net,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kindWire(kind),
        'baseUrl': baseUrl,
        'apiKeyRef': apiKeyRef,
        'modelsPath': modelsPath,
        'chatPath': chatPath,
        'imagesPath': imagesPath,
        'speechPath': speechPath,
        'authStyle': authWire(authStyle),
        'sessionHeader': sessionHeader,
        'userAgent': userAgent,
        'extraHeaders': extraHeaders.map((e) => e.toJson()).toList(),
        'extraBody': extraBody.map((e) => e.toJson()).toList(),
        'models': models.map((e) => e.toJson()).toList(),
        'modelsFetchedAt': modelsFetchedAt,
        'modelsSource': sourceWire(modelsSource),
        'builtIn': builtIn,
        'relay': relay,
        'enabled': enabled,
        if (net != null) 'net': net!.toJson(),
      };

  static Provider fromJson(Map<String, dynamic> j) {
    final rawKind = j['kind'] as String? ?? 'openai-chat';
    final legacyGemini = rawKind == 'gemini' ||
        rawKind == 'google-generative-ai' ||
        j['authStyle'] == 'x-goog-api-key';
    final storedBase = j['baseUrl'] as String? ?? '';
    return Provider(
        id: j['id'] as String,
        name: j['name'] as String? ?? j['id'] as String,
        kind: providerKindOf(rawKind),
        baseUrl: legacyGemini ? _legacyGeminiOpenAiBase(storedBase) : storedBase,
        apiKeyRef: j['apiKeyRef'] as String? ?? j['id'] as String,
        modelsPath: j['modelsPath'] as String? ?? '/models',
        chatPath: legacyGemini ? '/chat/completions' : j['chatPath'] as String? ?? '/chat/completions',
        // providers stored before the image and speech paths existed keep
        // the documented defaults, which is what those gateways already were
        imagesPath: j['imagesPath'] as String? ?? '/images/generations',
        speechPath: j['speechPath'] as String? ?? '/audio/speech',
        authStyle: authStyleOf(j['authStyle'] as String? ?? 'bearer'),
        sessionHeader: j['sessionHeader'] as String? ?? '',
        userAgent: j['userAgent'] as String? ?? '',
        relay: j['relay'] as bool? ?? false,
        extraHeaders: _kvList(j['extraHeaders']),
        extraBody: _kvList(j['extraBody']),
        models: ((j['models'] as List?) ?? const []).map((e) => ModelMeta.fromJson(e as Map<String, dynamic>)).toList(),
        modelsFetchedAt: (j['modelsFetchedAt'] as num?)?.toInt() ?? 0,
        modelsSource: modelSourceOf(j['modelsSource'] as String? ?? 'none'),
        builtIn: j['builtIn'] as bool? ?? false,
        enabled: j['enabled'] is bool ? j['enabled'] as bool : true,
        net: j['net'] is Map ? NetPolicy.fromJson(j['net'], partial: true) : null,
      );
  }

  /// Old native Gemini providers move to Google's OpenAI-compatible surface.
  static String _legacyGeminiOpenAiBase(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.host != 'generativelanguage.googleapis.com') return raw;
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if (path.endsWith('/openai')) return raw;
    return uri.replace(path: '$path/openai').toString();
  }

  static List<KeyValue> _kvList(Object? raw) =>
      ((raw as List?) ?? const []).map((e) => KeyValue.fromJson(e as Map<String, dynamic>)).toList();
}

class ChainNode {
  const ChainNode({required this.id, required this.providerId, required this.modelId, this.retries = 0, this.enabled = true, this.params = ModelParams.none, this.net});

  final String id;
  final String providerId;
  final String modelId;
  final int retries;
  final bool enabled;
  final ModelParams params;
  final NetPolicy? net;

  ChainNode copyWith({String? id, int? retries, bool? enabled, ModelParams? params, NetPolicy? net, bool inheritNet = false}) => ChainNode(
    id: id ?? this.id,
    providerId: providerId,
    modelId: modelId,
    retries: retries ?? this.retries,
    enabled: enabled ?? this.enabled,
    params: params ?? this.params,
    net: inheritNet ? null : net ?? this.net,
  );

  Map<String, dynamic> toJson() => {
    'id': id, 'providerId': providerId, 'modelId': modelId, 'retries': retries, 'enabled': enabled,
    'params': params.toJson(), if (net != null) 'net': net!.toJson(),
  };

  static ChainNode fromJson(Map<String, dynamic> j) => ChainNode(
        id: j['id'] as String,
        providerId: j['providerId'] as String,
        modelId: j['modelId'] as String,
        retries: (j['retries'] as num?)?.toInt() ?? 0,
        enabled: j['enabled'] as bool? ?? true,
        params: ModelParams.fromJson(j['params']),
        net: j['net'] is Map ? NetPolicy.fromJson(j['net'], partial: true) : null,
      );
}

class Compaction {
  const Compaction({required this.summary, required this.upToMessageId, required this.reasoningDigest, required this.createdAt});

  final String summary;
  final String upToMessageId;
  final String reasoningDigest;
  final int createdAt;

  Map<String, dynamic> toJson() => {'summary': summary, 'upToMessageId': upToMessageId, 'reasoningDigest': reasoningDigest, 'createdAt': createdAt};

  static Compaction fromJson(Map<String, dynamic> j) => Compaction(
        summary: j['summary'] as String? ?? '',
        upToMessageId: j['upToMessageId'] as String? ?? '',
        reasoningDigest: j['reasoningDigest'] as String? ?? '',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );
}

class CompactionSettings {
  const CompactionSettings({this.enabled = true, this.providerId = '', this.modelId = '', this.targetChars = 1200, this.triggerRatio = 0.75});

  final bool enabled;
  final String providerId;
  final String modelId;
  final int targetChars;
  final double triggerRatio;

  CompactionSettings copyWith({bool? enabled, String? providerId, String? modelId, int? targetChars, double? triggerRatio}) =>
      CompactionSettings(enabled: enabled ?? this.enabled, providerId: providerId ?? this.providerId, modelId: modelId ?? this.modelId, targetChars: targetChars ?? this.targetChars, triggerRatio: triggerRatio ?? this.triggerRatio);

  Map<String, dynamic> toJson() =>
      {'enabled': enabled, 'providerId': providerId, 'modelId': modelId, 'targetChars': targetChars, 'triggerRatio': triggerRatio};

  static CompactionSettings fromJson(Map<String, dynamic> j) => CompactionSettings(
        enabled: j['enabled'] as bool? ?? true,
        providerId: j['providerId'] as String? ?? '',
        modelId: j['modelId'] as String? ?? '',
        targetChars: (j['targetChars'] as num?)?.toInt() ?? 1200,
        triggerRatio: (j['triggerRatio'] as num?)?.toDouble() ?? 0.75,
      );
}

/// Pictures from the transcript that ride along with a request.
///
/// Chat Completions is stateless, so a reply resends the whole window and every
/// picture in it goes up again, base64 and all. That is the protocol; what the
/// client owes the user is a ceiling, and this is it. Older pictures keep their
/// `[Photo attached]` line so the model still knows a photo was there, it just
/// no longer pays to look at it again. The pictures the user is replying to
/// right now are never counted against it: they are the question, not history.
const int defaultHistoryImages = 3;
const int maxHistoryImages = 12;

class AiSettings {
  // 3: native Gemini settings were rewritten to the OpenAI-compatible shape.
  static const schemaVersion = 3;

  const AiSettings({
    required this.providers,
    required this.chain,
    required this.temperature,
    required this.maxOutput,
    required this.firstBubbleDelayMs,
    required this.bubbleGapScale,
    required this.pacingJitter,
    required this.stripMarkdownInCharacterMode,
    required this.compaction,
    this.userAgent = '',
    this.globalHeaders = const [],
    this.imageProviderId = '',
    this.imageModelId = '',
    this.imageSize = '1024x1024',
    this.historyImages = defaultHistoryImages,
    this.net = const NetPolicy(),
    this.cooldownEnabled = true,
    this.requestLogEnabled = true,
  });

  final List<Provider> providers;
  final List<ChainNode> chain;
  final double temperature;
  final int maxOutput;

  /// read time before the first bubble of a character mode turn
  final int firstBubbleDelayMs;

  /// multiplier on the pause between two character mode bubbles
  final double bubbleGapScale;

  /// 0 to 0.6, half span of the dice around every pacing value, 0 is a metronome
  final double pacingJitter;
  final bool stripMarkdownInCharacterMode;
  final CompactionSettings compaction;

  /// Sent as User-Agent on every ai request. Empty keeps [defaultUserAgent],
  /// which names the app and its version rather than bare runtime.
  final String userAgent;

  /// Headers sent with every ai request to every provider, under the
  /// per provider ones so a provider can override a key.
  final List<KeyValue> globalHeaders;

  /// Defaults for image generation. A persona may override every one of them;
  /// empty means "use this". They live here rather than on the chain because an
  /// image endpoint is not a chat model: it takes a prompt and returns pixels,
  /// and it has no business in the fallback chain that answers messages.
  ///
  /// Speech is deliberately not here. It has its own module (SpeechConfig),
  /// because a voice endpoint is not a chat provider either and folding it into
  /// this list made a user add a fake provider just to hear a character talk.
  final String imageProviderId;
  final String imageModelId;
  final String imageSize;

  /// Ceiling on the pictures a request carries, see [defaultHistoryImages].
  /// Zero sends none at all, not even the ones the user just sent.
  final int historyImages;
  final NetPolicy net;
  final bool cooldownEnabled;
  final bool requestLogEnabled;

  AiSettings copyWith({
    List<Provider>? providers,
    List<ChainNode>? chain,
    double? temperature,
    int? maxOutput,
    int? firstBubbleDelayMs,
    double? bubbleGapScale,
    double? pacingJitter,
    bool? stripMarkdownInCharacterMode,
    CompactionSettings? compaction,
    String? userAgent,
    List<KeyValue>? globalHeaders,
    String? imageProviderId,
    String? imageModelId,
    String? imageSize,
    int? historyImages,
    NetPolicy? net,
    bool? cooldownEnabled,
    bool? requestLogEnabled,
  }) =>
      AiSettings(
        providers: providers ?? this.providers,
        chain: chain ?? this.chain,
        temperature: temperature ?? this.temperature,
        maxOutput: maxOutput ?? this.maxOutput,
        firstBubbleDelayMs: firstBubbleDelayMs ?? this.firstBubbleDelayMs,
        bubbleGapScale: bubbleGapScale ?? this.bubbleGapScale,
        pacingJitter: pacingJitter ?? this.pacingJitter,
        stripMarkdownInCharacterMode: stripMarkdownInCharacterMode ?? this.stripMarkdownInCharacterMode,
        compaction: compaction ?? this.compaction,
        userAgent: userAgent ?? this.userAgent,
        globalHeaders: globalHeaders ?? this.globalHeaders,
        imageProviderId: imageProviderId ?? this.imageProviderId,
        imageModelId: imageModelId ?? this.imageModelId,
        imageSize: imageSize ?? this.imageSize,
        historyImages: historyImages ?? this.historyImages,
        net: net ?? this.net,
        cooldownEnabled: cooldownEnabled ?? this.cooldownEnabled,
        requestLogEnabled: requestLogEnabled ?? this.requestLogEnabled,
      );

  Map<String, dynamic> toJson() => {
        'schema': schemaVersion,
        'providers': providers.map((e) => e.toJson()).toList(),
        'chain': chain.map((e) => e.toJson()).toList(),
        'temperature': temperature,
        'maxOutput': maxOutput,
        'firstBubbleDelayMs': firstBubbleDelayMs,
        'bubbleGapScale': bubbleGapScale,
        'pacingJitter': pacingJitter,
        'stripMarkdownInCharacterMode': stripMarkdownInCharacterMode,
        'compaction': compaction.toJson(),
        'userAgent': userAgent,
        'globalHeaders': globalHeaders.map((e) => e.toJson()).toList(),
        'imageProviderId': imageProviderId,
        'imageModelId': imageModelId,
        'imageSize': imageSize,
        'historyImages': historyImages,
        'net': net.toJson(),
        'cooldownEnabled': cooldownEnabled,
        'requestLogEnabled': requestLogEnabled,
      };

  static AiSettings fromJson(Map<String, dynamic> j) => AiSettings(
        providers: ((j['providers'] as List?) ?? const []).map((e) => Provider.fromJson(e as Map<String, dynamic>)).toList(),
        chain: ((j['chain'] as List?) ?? const []).map((e) => ChainNode.fromJson(e as Map<String, dynamic>)).toList(),
        temperature: (j['temperature'] as num?)?.toDouble() ?? 1,
        maxOutput: (j['maxOutput'] as num?)?.toInt() ?? 0,
        firstBubbleDelayMs: (j['firstBubbleDelayMs'] as num?)?.toInt() ?? 1000,
        bubbleGapScale: (j['bubbleGapScale'] as num?)?.toDouble() ?? 1,
        pacingJitter: (j['pacingJitter'] as num?)?.toDouble() ?? 0.35,
        stripMarkdownInCharacterMode: j['stripMarkdownInCharacterMode'] as bool? ?? true,
        compaction: j['compaction'] is Map ? CompactionSettings.fromJson(j['compaction'] as Map<String, dynamic>) : const CompactionSettings(),
        userAgent: j['userAgent'] as String? ?? '',
        globalHeaders: ((j['globalHeaders'] as List?) ?? const []).map((e) => KeyValue.fromJson(e as Map<String, dynamic>)).toList(),
        imageProviderId: j['imageProviderId'] as String? ?? '',
        imageModelId: j['imageModelId'] as String? ?? '',
        imageSize: j['imageSize'] as String? ?? '1024x1024',
        // a settings blob written before this knob existed, or one edited by
        // hand, must not be able to talk the app into sending a thousand
        // pictures or none at all by accident
        historyImages: ((j['historyImages'] as num?)?.toInt() ?? defaultHistoryImages).clamp(0, maxHistoryImages),
        net: NetPolicy.fromJson(j['net']),
        cooldownEnabled: j['cooldownEnabled'] is bool ? j['cooldownEnabled'] as bool : true,
        requestLogEnabled: j['requestLogEnabled'] is bool ? j['requestLogEnabled'] as bool : true,
      );
}

const unknownContext = 0;

Provider? findProvider(AiSettings settings, String providerId) {
  for (final p in settings.providers) {
    if (p.id == providerId) return p;
  }
  return null;
}

ModelMeta? findModel(AiSettings settings, String providerId, String modelId) {
  final p = findProvider(settings, providerId);
  if (p == null) return null;
  for (final m in p.models) {
    if (m.id == modelId) return m;
  }
  return null;
}

/// What a chain node or model row shows as its title. The relay's `auto` is a
/// lane, not a model name, so it renders as a localized "Auto model" wherever
/// a raw id would otherwise read like gibberish to a beginner. [autoLabel]
/// supplies that word; everything else keeps its id.
String modelDisplayLabel(AiSettings settings, String providerId, String modelId, String Function() autoLabel) {
  if (modelId == 'auto') {
    final p = findProvider(settings, providerId);
    if (p?.relay ?? false) return autoLabel();
  }
  return modelId;
}

List<ChainNode> activeChain(AiSettings settings) => settings.chain.where((n) => n.enabled && findProvider(settings, n.providerId)?.enabled != false).toList();

bool chainReady(AiSettings settings) => activeChain(settings).isNotEmpty;

int contextWindowOf(AiSettings settings, ChainNode node) => findModel(settings, node.providerId, node.modelId)?.contextWindow ?? unknownContext;

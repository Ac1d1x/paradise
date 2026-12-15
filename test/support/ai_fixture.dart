import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai_config.dart';

/// Seeds one enabled provider with a single key, one model and one pool entry
/// so reply-path tests can run against a fake protocol client.
AiConfig seedTestAi(
  AiConfig ai, {
  String providerId = 't',
  String modelId = 'm1',
  String key = 'k1',
  bool vision = false,
  bool video = false,
  bool reasoning = false,
  int contextWindow = 128000,
  ApiProtocol protocol = ApiProtocol.openaiChat,
  List<ModelEntry> extraModels = const [],
}) {
  ai.addProvider(Provider(
    id: providerId,
    name: 'Test',
    protocol: protocol,
    baseUrl: 'https://example.test/v1',
    models: [
      ModelEntry(
        id: modelId,
        contextWindow: contextWindow,
        vision: vision,
        video: video,
        reasoning: reasoning,
      ),
      ...extraModels,
    ],
  ));
  ai.addKey(providerId, label: 'k', secret: key);
  ai.addPoolEntry(providerId, modelId);
  return ai;
}

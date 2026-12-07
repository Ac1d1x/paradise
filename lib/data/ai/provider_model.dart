import 'provider_types.dart';
import 'registry.dart';

export 'provider_types.dart';

ModelCaps capsOf(AiSettings settings, ChainNode node) {
  final model = findModel(settings, node.providerId, node.modelId);
  if (model == null) return const ModelCaps();
  // Stored capability lists can lag the bundled catalog.
  final enriched = enrich(model, node.providerId);
  return ModelCaps(vision: enriched.vision, video: enriched.video);
}

/// Allows any modality that at least one enabled chain node can accept.
ModelCaps chainCaps(AiSettings settings, List<ChainNode> chain) {
  var caps = const ModelCaps();
  for (final node in chain) {
    if (node.enabled) caps = caps | capsOf(settings, node);
  }
  return caps;
}

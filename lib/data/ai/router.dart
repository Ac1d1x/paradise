import 'health.dart';
import 'provider_model.dart';

enum SkipReason { providerMissing, providerDisabled, noKey, cooling }

class ResolvedKey {
  const ResolvedKey({required this.id, required this.label, required this.secret});

  final String id;
  final String label;
  final String secret;
}

class ResolvedTarget {
  const ResolvedTarget({required this.node, required this.provider, required this.keys, required this.params, required this.net});

  final ChainNode node;
  final Provider provider;
  final List<ResolvedKey> keys;
  final ModelParams params;
  final NetPolicy net;
}

class SkippedTarget {
  const SkippedTarget({required this.node, required this.reason, this.coolingLeft});

  final ChainNode node;
  final SkipReason reason;
  final Duration? coolingLeft;
}

class RoutePlan {
  const RoutePlan({required this.targets, this.skipped = const []});

  final List<ResolvedTarget> targets;
  final List<SkippedTarget> skipped;

  bool get runnable => targets.isNotEmpty;
}

class Router {
  const Router(this.health);

  final HealthBook health;

  RoutePlan plan({required AiSettings settings, required List<ResolvedKey> Function(String providerId) keysOf, List<ChainNode>? nodes}) {
    final ready = <ResolvedTarget>[];
    final cooling = <ResolvedTarget>[];
    final skipped = <SkippedTarget>[];
    for (final node in nodes ?? settings.chain) {
      if (!node.enabled) continue;
      final provider = findProvider(settings, node.providerId);
      if (provider == null) {
        skipped.add(SkippedTarget(node: node, reason: SkipReason.providerMissing));
        continue;
      }
      if (!provider.enabled) {
        skipped.add(SkippedTarget(node: node, reason: SkipReason.providerDisabled));
        continue;
      }
      final keys = <ResolvedKey>[];
      Duration? firstKeyReadyIn;
      for (final key in keysOf(provider.id)) {
        if (key.secret.trim().isEmpty) continue;
        final left = settings.cooldownEnabled ? health.keyCooling(provider.id, key.id) : null;
        if (left == null) {
          keys.add(key);
        } else if (firstKeyReadyIn == null || left < firstKeyReadyIn) {
          firstKeyReadyIn = left;
        }
      }
      if (keys.isEmpty) {
        skipped.add(SkippedTarget(node: node, reason: firstKeyReadyIn == null ? SkipReason.noKey : SkipReason.cooling, coolingLeft: firstKeyReadyIn));
        continue;
      }
      final target = ResolvedTarget(
        node: node,
        provider: provider,
        keys: List.unmodifiable(keys),
        params: node.params,
        net: settings.net.merge(provider.net).merge(node.net),
      );
      final deferred = settings.cooldownEnabled && health.targetCooling(provider.id, node.modelId) != null;
      (deferred ? cooling : ready).add(target);
    }
    return RoutePlan(targets: List.unmodifiable([...ready, ...cooling]), skipped: List.unmodifiable(skipped));
  }
}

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

  RoutePlan plan({required AiSettings settings, required List<ResolvedKey> Function(String providerId) keysOf, List<ChainNode>? nodes}) =>
      throw UnimplementedError();
}

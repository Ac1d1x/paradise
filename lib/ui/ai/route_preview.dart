import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import '../../data/ai/provider_model.dart';
import '../../data/ai/router.dart';
import '../../l10n/x.dart';
import '../tg_cells.dart';

int cooldownSeconds(Duration duration) =>
    (duration.inMicroseconds + Duration.microsecondsPerSecond - 1) ~/ Duration.microsecondsPerSecond;

class AiRoutePreview extends StatelessWidget {
  const AiRoutePreview({super.key, required this.settings, required this.plan, required this.coolingByNode});

  final AiSettings settings;
  final RoutePlan plan;
  final Map<String, Duration> coolingByNode;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final p = context.p;
    final textStyle = TextStyle(
        color: p.title, fontSize: 14, height: 1.4, fontWeight: FontWeight.w400, decoration: TextDecoration.none);

    String label(ChainNode node, String provider) =>
        '$provider / ${modelDisplayLabel(settings, node.providerId, node.modelId, () => l.relayAutoModel)}';
    String targetLabel(ResolvedTarget target) {
      final name = label(target.node, target.provider.name);
      final cooling = coolingByNode[target.node.id];
      return cooling != null ? l.aiRouteCoolingTarget(name, cooldownSeconds(cooling)) : name;
    }

    String skipLabel(SkippedTarget skipped) {
      final left = skipped.coolingLeft;
      final countdown = left != null && left > Duration.zero ? l.aiHealthCooling(cooldownSeconds(left)) : null;
      final reason = switch (skipped.reason) {
        SkipReason.providerMissing => l.aiRouteProviderMissing,
        SkipReason.providerDisabled => l.aiRouteProviderDisabled,
        SkipReason.noKey => countdown ?? l.aiHealthNoKey,
        SkipReason.cooling => countdown ?? l.aiHealthCoolingLabel,
      };
      final provider = findProvider(settings, skipped.node.providerId);
      return l.aiRouteSkipped(label(skipped.node, provider?.name ?? skipped.node.providerId), reason);
    }

    return TgSection(
      header: l.aiRouteTitle,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(21, 5, 21, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(plan.runnable ? l.aiRouteNext(plan.targets.map(targetLabel).join(' → ')) : l.aiRouteNone,
                style: textStyle),
            for (final skipped in plan.skipped)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(skipLabel(skipped), style: textStyle.copyWith(color: p.subtitle, fontSize: 13)),
              ),
          ]),
        ),
      ],
    );
  }
}

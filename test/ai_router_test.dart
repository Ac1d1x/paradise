import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/health.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/router.dart';

const _base = AiSettings(providers: [], chain: [], replyMode: ReplyMode.full, temperature: 1, maxOutput: 0,
  firstBubbleDelayMs: 0, bubbleGapScale: 1, pacingJitter: 0, stripMarkdownInCharacterMode: false, compaction: CompactionSettings());
const _key = ResolvedKey(id: 'key', label: 'Primary', secret: 'fixture-secret');
const _backupKey = ResolvedKey(id: 'backup', label: 'Backup', secret: 'other-fixture-secret');

ChainNode _node(String id, {String provider = 'ready'}) => ChainNode(id: id, providerId: provider, modelId: id);
Iterable<String> _ids(RoutePlan plan) => plan.targets.map((target) => target.node.id);

void main() {
  late HealthBook health;
  late Router router;
  late Provider provider;

  setUp(() {
    health = HealthBook(now: () => DateTime.utc(2026));
    router = Router(health);
    provider = Provider.defaults(id: 'ready', name: 'Ready');
  });
  tearDown(() => health.dispose());

  void cool(String model) {
    for (var failure = 0; failure < 2; failure++) {
      health.onFailure(providerId: 'ready', keyId: 'key', modelId: model, error: const AiError(AiErrorKind.network, 'offline'));
    }
  }

  test('missing, disabled and keyless providers are skipped without blocking others', () {
    final settings = _base.copyWith(
      providers: [Provider.defaults(id: 'paused', name: 'Paused', enabled: false), Provider.defaults(id: 'missingKey', name: 'Keyless'), provider],
      chain: [_node('absent', provider: 'absent'), _node('paused', provider: 'paused'), _node('no-key', provider: 'missingKey'),
        _node('disabled-node').copyWith(enabled: false), _node('works')],
    );
    final lookedUp = <String>[];
    final plan = router.plan(settings: settings, keysOf: (id) {
      lookedUp.add(id);
      return id == 'missingKey' ? const [ResolvedKey(id: 'empty', label: 'Empty', secret: '  ')] : const [_key];
    });
    expect(plan.runnable, isTrue);
    expect(lookedUp, ['missingKey', 'ready']);
    expect(_ids(plan), ['works']);
    expect(plan.skipped.map((skip) => (skip.node.id, skip.reason)), [
      ('absent', SkipReason.providerMissing), ('paused', SkipReason.providerDisabled), ('no-key', SkipReason.noKey),
    ]);
    final onlyMissing = router.plan(settings: settings, nodes: [_node('absent', provider: 'absent')], keysOf: (_) => const []);
    expect(onlyMissing.runnable, isFalse);
    expect(onlyMissing.skipped.single.reason, SkipReason.providerMissing);
  });

  test('target cooling partitions stably, but never discards all-cooling targets', () {
    cool('alpha');
    cool('gamma');
    final settings = _base.copyWith(providers: [provider], chain: [_node('alpha'), _node('beta'), _node('gamma'), _node('delta')]);
    final plan = router.plan(settings: settings, keysOf: (_) => const [_key]);
    expect(_ids(plan), ['beta', 'delta', 'alpha', 'gamma']);
    expect(plan.skipped, isEmpty);
    final allCooling = router.plan(settings: settings, nodes: [_node('gamma'), _node('alpha')], keysOf: (_) => const [_key]);
    expect(allCooling.runnable, isTrue);
    expect(_ids(allCooling), ['gamma', 'alpha']);
    expect(allCooling.skipped, isEmpty);
    expect(router.plan(settings: settings, nodes: const [], keysOf: (_) => const [_key]).runnable, isFalse);
  });

  test('configured keys on cooldown are distinguished from a missing key', () {
    health.onFailure(providerId: 'ready', keyId: 'key', modelId: 'alpha', error: const AiError(AiErrorKind.auth, 'invalid'));
    health.onFailure(providerId: 'ready', keyId: 'backup', modelId: 'alpha', error: const AiError(AiErrorKind.rate, 'wait'));
    final settings = _base.copyWith(providers: [provider], chain: [_node('alpha')]);
    final plan = router.plan(settings: settings, keysOf: (_) => const [_key, _backupKey]);
    expect(plan.runnable, isFalse);
    expect(plan.skipped.single.reason, SkipReason.cooling);
    expect(plan.skipped.single.coolingLeft, const Duration(seconds: 20));

    final ready = const ResolvedKey(id: 'third', label: 'Third', secret: 'third-key');
    final withSpare = router.plan(settings: settings, keysOf: (_) => [_key, ready, _backupKey]);
    expect(withSpare.targets.single.keys, [ready]);
  });

  test('cooldown disabled retains original order and cooled keys', () {
    cool('alpha');
    health.onFailure(providerId: 'ready', keyId: 'key', modelId: 'alpha', error: const AiError(AiErrorKind.quota, 'balance'));
    final settings = _base.copyWith(providers: [provider], chain: [_node('alpha'), _node('beta')], cooldownEnabled: false);
    final plan = router.plan(settings: settings, keysOf: (_) => const [_key]);
    expect(_ids(plan), ['alpha', 'beta']);
    expect(plan.targets.first.keys, [_key]);
    expect(plan.skipped, isEmpty);
  });

  test('the plan passes params and merges global, provider, then node deadlines', () {
    const params = ModelParams(temperature: 0.35, maxOutput: 321, reasoning: ReasoningEffort.low);
    final settings = _base.copyWith(
      providers: [Provider.defaults(id: 'ready', name: 'Relay', net: const NetPolicy.override(connectMs: 30000, idleMs: 75000))],
      chain: [_node('alpha').copyWith(params: params, net: const NetPolicy.override(connectMs: 12000, totalMs: 90000))],
      net: const NetPolicy(connectMs: 20000, firstEventMs: 55000),
    );
    final target = router.plan(settings: settings, keysOf: (_) => const [_key]).targets.single;
    expect(target.params, same(params));
    expect(target.net.toJson(), {'connectMs': 12000, 'firstEventMs': 55000, 'idleMs': 75000, 'totalMs': 90000});
  });
}

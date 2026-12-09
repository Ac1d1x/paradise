import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai/request_log.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/ai/ai_diagnostics_page.dart';
import 'package:paradise/ui/ai/route_preview.dart';
import 'package:paradise/ui/ai_model_picker.dart';
import 'package:paradise/ui/ai_settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AiConfig> _config() async {
  SharedPreferences.setMockInitialValues({});
  final cfg = await AiConfig.load();
  addTearDown(cfg.dispose);
  return cfg;
}

Future<void> _openTab(WidgetTester tester, AiConfig cfg, String tab) async {
  tester.view.physicalSize = const Size(430, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(AiScope(
    config: cfg,
    child: const MaterialApp(
      locale: Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AiSettingsPage(),
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text(tab));
  await tester.pumpAndSettle();
}

Finder _node(ChainNode node) => find.byKey(ValueKey('ai.node.${node.id}'));

Finder _nodeText(ChainNode node, Pattern label) =>
    find.descendant(of: _node(node), matching: find.textContaining(label));

Future<void> _pickNodeAction(WidgetTester tester, ChainNode node, String action) async {
  await tester.tap(find.descendant(of: _node(node), matching: find.byTooltip('Node actions')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action).last);
  await tester.pumpAndSettle();
}

Finder _field(String id) => find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(EditableText));

void main() {
  testWidgets('chain badges and route distinguish cooled targets, disabled providers, and missing keys',
      (tester) async {
    final cfg = await _config();
    cfg.addChainNode('openai', 'primary');
    cfg.addChainNode('anthropic', 'backup');
    cfg.addChainNode('deepseek', 'missing-key');
    cfg.addChainNode('siliconflow', 'disabled-provider');
    final primaryKey = cfg.addKey('openai', label: 'Main', secret: 'primary-test-key');
    final backupKey = cfg.addKey('anthropic', label: 'Backup', secret: 'backup-test-key');
    cfg.addKey('siliconflow', label: 'Disabled', secret: 'unused-test-key');
    cfg.patchProvider('siliconflow', (provider) => provider.enabled = false);

    final health = cfg.gateway.health;
    health.onSuccess(providerId: 'openai', keyId: primaryKey.id, modelId: 'primary', ttftMs: 125);
    health.onSuccess(providerId: 'anthropic', keyId: backupKey.id, modelId: 'backup', ttftMs: 230);
    final [primary, backup, missing, disabled] = cfg.settings.chain;
    await _openTab(tester, cfg, 'Chain');

    expect(_nodeText(primary, 'Healthy'), findsOneWidget);
    expect(_nodeText(primary, 'TTFT: 125 ms'), findsOneWidget);
    expect(_nodeText(missing, 'Missing API key'), findsOneWidget);
    expect(_nodeText(disabled, 'Disabled'), findsOneWidget);

    for (var attempt = 0; attempt < 2; attempt++) {
      health.onFailure(
          providerId: 'openai',
          keyId: primaryKey.id,
          modelId: 'primary',
          error: const AiError(AiErrorKind.server, 'unavailable'));
    }
    await tester.pumpAndSettle();
    final preview = find.byType(AiRoutePreview);
    expect(_nodeText(primary, RegExp(r'Cooling down \([1-9]\d* s\)')), findsOneWidget);
    expect(_nodeText(primary, 'TTFT: 125 ms'), findsOneWidget);
    expect(
        find.descendant(
            of: preview, matching: find.textContaining('Anthropic / backup → OpenAI / primary (cooling down:')),
        findsOneWidget);
    expect(
        find.descendant(of: preview, matching: find.textContaining('missing-key · Missing API key')), findsOneWidget);
    expect(find.descendant(of: preview, matching: find.textContaining('disabled-provider · Provider disabled')),
        findsOneWidget);

    for (var attempt = 0; attempt < 2; attempt++) {
      health.onFailure(
          providerId: 'anthropic',
          keyId: backupKey.id,
          modelId: 'backup',
          error: const AiError(AiErrorKind.server, 'unavailable'));
    }
    await tester.pumpAndSettle();
    expect(_nodeText(backup, 'Cooling down'), findsOneWidget);
    expect(
        tester.widget<AiRoutePreview>(preview).plan.targets.map((target) => target.node.id), [primary.id, backup.id]);

    final clear = find.text('Clear all cooldowns');
    await tester.scrollUntilVisible(clear, 180);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(health.statusOf('openai', 'primary').coolingLeft, isNull);
    expect(health.statusOf('anthropic', 'backup').coolingLeft, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('node badges report key health only when no usable key is unaffected', (tester) async {
    final cfg = await _config();
    cfg.addChainNode('openai', 'main-model');
    final node = cfg.settings.chain.single;
    final first = cfg.addKey('openai', label: 'First', secret: 'test-first');
    final second = cfg.addKey('openai', label: 'Second', secret: 'test-second');
    cfg.addKey('openai', label: 'Disabled key', secret: 'test-disabled', enabled: false);
    final health = cfg.gateway.health;
    health.onSuccess(providerId: 'openai', keyId: first.id, modelId: node.modelId, ttftMs: 123);
    await _openTab(tester, cfg, 'Chain');

    const badKey = AiError(AiErrorKind.auth, 'rejected');
    health.onFailure(providerId: 'openai', keyId: first.id, modelId: node.modelId, error: badKey);
    await tester.pumpAndSettle();
    expect(_nodeText(node, 'Healthy'), findsOneWidget);
    expect(_nodeText(node, 'Invalid key'), findsNothing);

    health.onFailure(providerId: 'openai', keyId: second.id, modelId: node.modelId, error: badKey);
    await tester.pumpAndSettle();
    expect(_nodeText(node, 'Invalid key · Cooling down'), findsOneWidget);
    expect(_nodeText(node, 'TTFT: 123 ms'), findsOneWidget);
    expect(_nodeText(node, 'Missing API key'), findsNothing);

    health.onFailure(
        providerId: 'openai',
        keyId: second.id,
        modelId: node.modelId,
        error: const AiError(AiErrorKind.quota, 'out of credit'));
    await tester.pumpAndSettle();
    expect(_nodeText(node, 'Quota exhausted · Cooling down'), findsOneWidget);

    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    expect(_node(node), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('node overrides validate, duplicate, and return to inherited defaults', (tester) async {
    final cfg = await _config();
    cfg.addChainNode('openai', 'params-model');
    final original = cfg.settings.chain.single;
    await _openTab(tester, cfg, 'Chain');
    await _pickNodeAction(tester, original, 'Edit parameters');

    final temperature = _field('ai.node.temperature');
    final maxOutput = _field('ai.node.maxOutput');
    final topP = _field('ai.node.topP');
    final connect = _field('ai.timeout.connectMs');
    await tester.enterText(temperature, '0.45');
    await tester.enterText(maxOutput, '2048');
    await tester.enterText(topP, '1.1');
    await tester.enterText(connect, '18000');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(find.text('Top-P: enter a value from 0 to 1.'), findsOneWidget);
    expect(cfg.settings.chain.single.params.temperature, isNull);

    await tester.enterText(topP, '0.85');
    await tester.tap(find.text('Reasoning effort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('High').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();

    final configured = cfg.settings.chain.single;
    expect(configured.params.temperature, .45);
    expect(configured.params.maxOutput, 2048);
    expect(configured.params.topP, .85);
    expect(configured.params.reasoning, ReasoningEffort.high);
    expect(configured.net?.connectMs, 18000);
    expect(configured.net?.firstEventMs, 0);

    await _pickNodeAction(tester, original, 'Duplicate node');
    final duplicate = cfg.settings.chain.last;
    expect(cfg.settings.chain, hasLength(2));
    expect(duplicate.id, isNot(original.id));
    expect(duplicate.params.toJson(), configured.params.toJson());
    expect(duplicate.net?.toJson(), configured.net?.toJson());

    await _pickNodeAction(tester, original, 'Edit parameters');
    for (final field in [temperature, maxOutput, topP, connect]) {
      await tester.enterText(field, '');
    }
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    final inherited = cfg.settings.chain.first;
    expect(inherited.params.temperature, isNull);
    expect(inherited.params.maxOutput, isNull);
    expect(inherited.params.topP, isNull);
    expect(inherited.net, isNull);
    expect(cfg.settings.chain.last.net?.connectMs, 18000);
  });

  testWidgets('advanced settings persist timeouts, cooldown, and log switches', (tester) async {
    final cfg = await _config();
    await _openTab(tester, cfg, 'Advanced');
    await tester.tap(find.text('Enable failure cooldowns'));
    await tester.tap(find.text('Record requests'));
    await tester.tap(find.text('Timeouts (ms)'));
    await tester.pumpAndSettle();

    await tester.enterText(_field('ai.timeout.connectMs'), '22000');
    await tester.enterText(_field('ai.timeout.firstEventMs'), '48000');
    await tester.enterText(_field('ai.timeout.idleMs'), '90000');
    await tester.enterText(_field('ai.timeout.totalMs'), '120000');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();

    expect(cfg.settings.cooldownEnabled, isFalse);
    expect(cfg.settings.requestLogEnabled, isFalse);
    expect(cfg.settings.net.toJson(), {'connectMs': 22000, 'firstEventMs': 48000, 'idleMs': 90000, 'totalMs': 120000});
  });

  testWidgets('request log displays, copies, and clears only redacted entries', (tester) async {
    final cfg = await _config();
    const secret = 'sk-request-log-test-secret';
    cfg.addKey('openai', label: 'Office', secret: secret);
    final log = cfg.gateway.log;
    log.add(RequestLogEntry(
      at: DateTime(2026, 12, 8, 13, 30, 7),
      kind: 'probe',
      providerName: 'OpenAI',
      model: 'log-model',
      keyLabel: 'Office',
      protocol: 'openai-chat',
      outcome: 'error',
      status: 401,
      errorKind: AiErrorKind.auth,
      message: 'Authorization: Bearer $secret',
      ttftMs: 102,
      totalMs: 400,
      attempts: 2,
    ));

    String? clipboard;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _openTab(tester, cfg, 'Advanced');
    await tester.tap(find.text('Request log'));
    await tester.pumpAndSettle();

    expect(find.byType(AiDiagnosticsPage), findsOneWidget);
    expect(find.textContaining('13:30:07'), findsOneWidget);
    expect(find.text('Probe'), findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('OpenAI · log-model'), findsOneWidget);
    expect(find.text('Key: Office'), findsOneWidget);
    expect(find.text('TTFT: 102 ms'), findsOneWidget);
    expect(find.text('Total: 400 ms'), findsOneWidget);
    expect(find.text('Attempts: 2'), findsOneWidget);
    expect(find.textContaining('Error: auth · HTTP 401'), findsOneWidget);
    expect(find.textContaining('[redacted]'), findsOneWidget);
    expect(find.textContaining(secret), findsNothing);

    await tester.tap(find.text('Copy all'));
    await tester.pumpAndSettle();
    expect(clipboard, log.export());
    expect(clipboard, isNot(contains(secret)));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('No requests recorded'), findsOneWidget);
    expect(find.text('OpenAI · log-model'), findsNothing);
    expect(log.entries, isEmpty);
  });
}

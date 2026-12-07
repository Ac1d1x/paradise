import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paradise/core/overlays.dart';
import 'package:paradise/core/ui_kit.dart';
import 'package:paradise/data/ai/errors.dart';
import 'package:paradise/data/ai/fetcher.dart';
import 'package:paradise/data/ai/gateway.dart';
import 'package:paradise/data/ai/health.dart';
import 'package:paradise/data/ai/provider_model.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/ai/provider_wizard.dart';
import 'package:paradise/ui/ai_model_picker.dart';
import 'package:paradise/ui/ai_widgets.dart';
import 'package:paradise/ui/provider_detail_page.dart';

void main() {
  testWidgets('wizard checks connectivity, models and reply, then offers the first model', (tester) async {
    final (stored, config, home) = await _boot(tester);
    final l = home.l;
    final previous = stored.settings.providers.length;
    final list = Completer<ModelListResult>();
    final reply = Completer<ProbeResult>();
    config.gateway.listReply = list.future;
    config.gateway.probeReply = reply.future;

    unawaited(openProviderWizard(home));
    await tester.pumpAndSettle();
    expect(find.text(l.provProtocol), findsNothing);
    await _tap(tester, l.aiWizPreset);
    await _tap(tester, 'DeepSeek');
    final inputs = find.byType(EditableText);
    expect(inputs, findsNWidgets(2));
    expect(tester.widget<EditableText>(inputs.first).controller.text, 'https://api.deepseek.com/v1');
    expect(tester.widget<EditableText>(inputs.last).obscureText, isTrue);
    await tester.enterText(inputs.first, ' api.deepseek.com/v1/chat/completions/ ');
    await tester.enterText(inputs.last, 'wizard-test-key');
    await _tap(tester, l.aiTabAdvanced);
    expect(find.text(l.aiWizOpenAiChat), findsOneWidget);
    await _tap(tester, l.aiWizDetect);

    final listed = config.gateway.lists.single;
    final providerId = listed.provider.id;
    expect(listed.provider.baseUrl, 'https://api.deepseek.com/v1');
    expect(listed.provider.kind, ProviderKind.openaiChat);
    expect(listed.draftKey, 'wizard-test-key');
    expect(listed.keyId, isNull);
    expect(stored.providerOf(providerId), isNull);
    expect(stored.keysOf(providerId), isEmpty);
    expect(config.gateway.probes, isEmpty);
    expect(find.text(l.aiWizChecking), findsOneWidget);
    expect(find.text(l.aiWizWaiting), findsNWidgets(2));

    list.complete(_models(['deepseek-chat', 'deepseek-reasoner']));
    await tester.pumpAndSettle();
    expect(find.text(l.provConnectionWorks), findsOneWidget);
    expect(find.text(l.provCountModels(2)), findsOneWidget);
    expect(find.text(l.aiWizChecking), findsOneWidget);
    final probed = config.gateway.probes.single;
    expect(probed.model, 'deepseek-chat');
    expect(probed.draftKey, listed.draftKey);
    expect(probed.cancel, same(listed.cancel));
    expect(stored.providerOf(providerId), isNull);

    reply.complete(const ProbeResult(ok: true, latencyMs: 23));
    await tester.pumpAndSettle();
    expect(find.text(l.aiWizLatency(23)), findsOneWidget);
    expect(find.text(l.aiWizSeedModel('deepseek-chat')), findsOneWidget);
    expect(stored.settings.providers, hasLength(previous + 1));
    final provider = stored.providerOf(providerId)!;
    expect(provider.builtIn, isFalse);
    expect(provider.models.map((model) => model.id), ['deepseek-chat', 'deepseek-reasoner']);
    expect(stored.keysOf(providerId).single.secret, 'wizard-test-key');
    expect(stored.settings.chain, isEmpty);
    await _tap(tester, l.actionAdd);
    expect(stored.settings.chain.single.providerId, providerId);
    expect(stored.settings.chain.single.modelId, 'deepseek-chat');
    await _tap(tester, l.actionDone);
    expect(tester.widget<ProviderDetailPage>(find.byType(ProviderDetailPage)).providerId, providerId);
  });

  testWidgets('wizard keeps independent failure reasons and can add after 404 and a failed reply', (tester) async {
    final (stored, config, home) = await _boot(tester);
    final l = home.l;
    const secret = 'wizard-key-must-not-appear';
    config.gateway.listReply = Future.value(const ModelListResult(
      models: [],
      source: ModelSource.none,
      fetchedAt: 1,
      connected: true,
      error: AiError(AiErrorKind.notFound, 'No list endpoint: Bearer $secret', 404),
    ));
    config.gateway.probeReply = Future.value(const ProbeResult(
      ok: false,
      latencyMs: 9,
      error: AiError(AiErrorKind.auth, 'Reply rejected key=$secret', 401),
    ));
    unawaited(openProviderWizard(home));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'relay.example.test/responses/');
    await tester.enterText(find.byType(EditableText).last, secret);
    await _tap(tester, l.aiWizDetect);

    final provider = config.gateway.lists.single.provider;
    expect(provider.kind, ProviderKind.openaiResponses);
    expect(provider.baseUrl, 'https://relay.example.test');
    expect(provider.chatPath, '/responses');
    expect(config.gateway.probes.single.model, isNotEmpty);
    expect(find.text(l.provConnectionWorks), findsOneWidget);
    expect(find.textContaining('No list endpoint'), findsOneWidget);
    expect(find.textContaining(l.aiWizMissingV1), findsOneWidget);
    expect(find.textContaining('Reply rejected'), findsOneWidget);
    expect(find.textContaining(secret), findsNothing);
    expect(stored.providerOf(provider.id), isNull);
    await _tap(tester, l.aiWizAddAnyway);
    expect(stored.providerOf(provider.id), isNotNull);
    expect(stored.keyOf(provider.id), secret);
    expect(stored.settings.chain, isEmpty);
    expect(find.text(l.aiWizSeedChain), findsNothing);
    await _tap(tester, l.actionDone);
    expect(find.byType(ProviderDetailPage), findsOneWidget);
  });

  testWidgets('canceling a draft stops detection without saving anything', (tester) async {
    final (stored, config, home) = await _boot(tester);
    final list = Completer<ModelListResult>();
    config.gateway.listReply = list.future;
    unawaited(openProviderWizard(home));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).first, 'https://example.test/v1');
    await tester.enterText(find.byType(EditableText).last, 'canceled-key');
    await _tap(tester, home.l.aiWizDetect);
    await _tap(tester, home.l.actionCancel);
    final call = config.gateway.lists.single;
    expect(call.cancel!.cancelled, isTrue);
    list.complete(_models(['unused-model']));
    await tester.pumpAndSettle();
    expect(config.gateway.probes, isEmpty);
    expect(stored.providerOf(call.provider.id), isNull);
    expect(stored.keysOf(call.provider.id), isEmpty);
    expect(find.text(home.l.aiWizDetect), findsOneWidget);
  });

  testWidgets('key pool adds, edits, disables, tests and deletes keys without revealing them', (tester) async {
    final (stored, config, home) = await _boot(tester);
    final l = home.l;
    await openProviderDetail(home, 'openai');
    await tester.pumpAndSettle();
    await _tap(tester, l.aiKeyPool);
    expect(find.text(l.aiKeyEmpty).hitTestable(), findsOneWidget);
    await _tap(tester, l.aiKeyAdd);

    final editor = find.descendant(of: find.byType(TgSheet).last, matching: find.byType(EditableText));
    const secret = 'private-pool-test-1234';
    await tester.enterText(editor.first, 'Primary');
    await tester.enterText(editor.last, secret);
    await _tap(tester, l.actionSave);
    final key = stored.keysOf('openai').single;
    expect(key.secret, secret);
    expect(find.textContaining('****1234'), findsOneWidget);
    expect(find.textContaining(secret), findsNothing);

    await _tap(tester, 'Primary');
    await _tap(tester, l.actionEdit);
    expect(tester.widget<EditableText>(editor.last).controller.text, isEmpty);
    await tester.enterText(editor.first, 'Backup');
    await _tap(tester, l.actionSave);
    final edited = stored.keysOf('openai').single;
    expect((edited.id, edited.label, edited.secret), (key.id, 'Backup', secret));

    final backingRow = find.ancestor(of: find.text('Backup'), matching: find.byType(AiRow));
    await tester.tap(find.descendant(of: backingRow, matching: find.byType(TgSwitch)));
    await tester.pumpAndSettle();
    expect(stored.keysOf('openai').single.enabled, isFalse);
    expect(stored.keyOf('openai'), isEmpty);

    config.gateway.probeReply = Future.value(const ProbeResult(ok: true, latencyMs: 8));
    await _tap(tester, 'Backup');
    await _tap(tester, l.aiKeyTest);
    expect(config.gateway.probes.single.keyId, key.id);
    expect(config.gateway.probes.single.draftKey, isNull);
    expect(stored.keysOf('openai').single.enabled, isFalse);
    await _tap(tester, 'Backup');
    await _tap(tester, l.actionDelete);
    await _tap(tester, l.actionDelete);
    expect(stored.keysOf('openai'), isEmpty);
    expect(find.text('Backup'), findsNothing);
    await _drainBulletins(tester);
  });

  testWidgets('key pool listens to health and counts down a cooling key', (tester) async {
    final (stored, config, home) = await _boot(tester);
    final l = home.l;
    final key = stored.addKey('openai', label: 'Pool key', secret: 'tiny');
    await openProviderDetail(home, 'openai');
    await tester.pumpAndSettle();
    await _tap(tester, l.aiKeyPool);
    expect(find.textContaining('********'), findsOneWidget);
    expect(find.textContaining('tiny'), findsNothing);
    expect(find.textContaining(l.aiKeyUnknown), findsOneWidget);

    config.health.onSuccess(providerId: 'openai', keyId: key.id, modelId: 'chat', ttftMs: 9);
    await tester.pump();
    expect(find.textContaining(l.aiKeyHealthy), findsOneWidget);

    for (final (kind, status, expected) in [
      (AiErrorKind.auth, 401, l.aiKeyInvalid),
      (AiErrorKind.quota, 402, l.aiKeyQuota),
      (AiErrorKind.rate, 429, l.aiKeyCooling(3)),
    ]) {
      config.health.onFailure(
        providerId: 'openai',
        keyId: key.id,
        modelId: 'chat',
        error: AiError(kind, 'test failure', status, const Duration(seconds: 3)),
      );
      await tester.pump();
      expect(find.textContaining(expected), findsOneWidget);
    }
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining(l.aiKeyCooling(2)), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining(l.aiKeyCooling(2)), findsNothing);
  });

  testWidgets('detail collapses advanced settings and disabling a provider preserves its chain node', (tester) async {
    final (stored, _, home) = await _boot(tester);
    final l = home.l;
    stored.addChainNode('openai', 'existing-model');
    final node = stored.settings.chain.single;
    await openProviderDetail(home, 'openai');
    await tester.pumpAndSettle();

    final advanced = [
      l.provChatPath,
      l.provEnabledModelsPath,
      l.provEnabledImagesPath,
      l.provEnabledSpeechPath,
      l.provSessionHeader,
      l.provUserAgent,
      l.provExtraHeaders,
      l.provEnabledExtraBody
    ];
    for (final label in advanced) {
      expect(find.text(label), findsNothing);
    }
    await _tap(tester, l.aiTabAdvanced);
    for (final label in advanced) {
      expect(find.text(label), findsOneWidget);
    }
    await _tap(tester, l.aiTabAdvanced);
    await _tap(tester, l.provEnabledTitle);
    expect(stored.providerOf('openai')!.enabled, isFalse);
    expect(stored.settings.chain.single, same(node));
    expect(activeChain(stored.settings), isEmpty);
    await _tap(tester, l.provEnabledTitle);
    expect(activeChain(stored.settings).single, same(node));
  });

  testWidgets('detail probes an explicitly chosen key and model without changing the chain', (tester) async {
    final (stored, config, home) = await _boot(tester);
    final l = home.l;
    stored.addKey('openai', label: 'Primary', secret: 'primary-key');
    final target = stored.addKey('openai', label: 'Secondary', secret: 'secondary-key');
    config.gateway.probeReply = Future.value(const ProbeResult(ok: true, latencyMs: 12, replySnippet: 'OK'));
    await openProviderDetail(home, 'openai');
    await tester.pumpAndSettle();
    await _detailTap(tester, l.provTest);
    await _tap(tester, l.provApiKey);
    await _tap(tester, 'Secondary');
    await tester.enterText(
        find.descendant(of: find.byType(TgSheet).last, matching: find.byType(EditableText)), 'manual-model');
    await _tap(tester, l.aiKeyRunTest);
    final probe = config.gateway.probes.single;
    expect(probe.keyId, target.id);
    expect(probe.model, 'manual-model');
    expect(probe.draftKey, isNull);
    expect(find.text(l.provTestOk('OK')), findsOneWidget);
    expect(stored.settings.chain, isEmpty);
  });

  testWidgets('export strips credentials and duplicate keeps settings but not keys', (tester) async {
    final (stored, _, home) = await _boot(tester);
    final l = home.l;
    const secret = 'private-export/a+b';
    stored.addKey('openai', label: 'secret pool', secret: secret);
    stored.patchProvider('openai', (provider) {
      provider.baseUrl = 'https://url-user:base-password@api.example.test:8443/v1?token=base-query#base-fragment';
      provider.modelsPath = 'https://cdn-user:path-password@api.example.test/models?auth=path-query';
      provider.imagesPath = '/images/generations?access_token=image-query';
      provider.speechPath = '/voice/${Uri.encodeComponent(secret)}';
      provider.extraHeaders = const [KeyValue('Authorization', 'Bearer header-password')];
      provider.extraBody = const [KeyValue('.credentials.token', 'body-password')];
      provider.models = [emptyModel('chat-model', 'Model $secret')];
      provider.enabled = false;
      provider.net = const NetPolicy.override(connectMs: 1234);
    });
    final original = stored.providerOf('openai')!;
    String? clipboard;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await openProviderDetail(home, original.id);
    await tester.pumpAndSettle();
    await _detailTap(tester, l.provEnabledExport);
    final exported = jsonDecode(clipboard!) as Map<String, dynamic>;
    expect(exported['baseUrl'], 'https://api.example.test:8443/v1');
    expect(exported['modelsPath'], 'https://api.example.test/models');
    expect(exported['imagesPath'], '/images/generations');
    expect(exported['speechPath'], isEmpty);
    for (final field in ['authStyle', 'apiKeyRef', 'keys', 'extraHeaders', 'extraBody']) {
      expect(exported, isNot(contains(field)));
    }
    for (final value in [
      secret,
      Uri.encodeComponent(secret),
      'secret pool',
      'url-user',
      'base-password',
      'base-query',
      'base-fragment',
      'cdn-user',
      'path-password',
      'path-query',
      'image-query',
      'header-password',
      'body-password'
    ]) {
      expect(clipboard, isNot(contains(value)));
    }

    await _detailTap(tester, l.provEnabledDuplicate);
    final copy =
        stored.settings.providers.singleWhere((provider) => provider.name == l.provEnabledCopyName(original.name));
    expect(copy.id, isNot(original.id));
    expect(copy.apiKeyRef, copy.id);
    expect(copy.builtIn, isFalse);
    expect(copy.enabled, isFalse);
    expect(copy.net!.connectMs, 1234);
    expect(copy.extraHeaders.single.value, 'Bearer header-password');
    expect(stored.keysOf(copy.id), isEmpty);
    expect(stored.keysOf(original.id).single.secret, secret);
    await _drainBulletins(tester);
  });
}

ModelListResult _models(List<String> ids) => ModelListResult(
      models: [for (final id in ids) emptyModel(id).copyWith(source: ModelSource.api)],
      source: ModelSource.api,
      fetchedAt: 1,
      connected: true,
    );

Future<(AiConfig, _UiConfig, BuildContext)> _boot(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(430, 940);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final stored = await AiConfig.load();
  final config = _UiConfig(stored, HealthBook(now: tester.binding.clock.now));
  addTearDown(stored.dispose);
  addTearDown(config.dispose);
  const host = ValueKey('provider-ui-test-host');
  await tester.pumpWidget(AiScope(
    config: config,
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const SizedBox.expand(key: host),
    ),
  ));
  await tester.pumpAndSettle();
  return (stored, config, tester.element(find.byKey(host)));
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.pump();
  await tester.tap(find.text(label).hitTestable().last);
  await tester.pumpAndSettle();
}

Future<void> _detailTap(WidgetTester tester, String label) async {
  final target = find.text(label);
  if (target.hitTestable().evaluate().isEmpty) {
    final scrollable =
        find.descendant(of: find.byType(ProviderDetailPage).last, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(target, 220, scrollable: scrollable);
  }
  await _tap(tester, label);
}

Future<void> _drainBulletins(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 2200));
  await tester.pumpAndSettle();
}

typedef _GatewayCall = ({Provider provider, String? keyId, String? draftKey, String? model, AiCancel? cancel});

class _UiGateway extends AiGateway {
  _UiGateway(super.config);

  final lists = <_GatewayCall>[];
  final probes = <_GatewayCall>[];
  Future<ModelListResult>? listReply;
  Future<ProbeResult>? probeReply;

  @override
  Future<ModelListResult> listModels(Provider provider, {String? keyId, String? draftKey, AiCancel? cancel}) {
    lists.add((provider: provider.copy(), keyId: keyId, draftKey: draftKey, model: null, cancel: cancel));
    return listReply ?? (throw StateError('Unexpected model-list request'));
  }

  @override
  Future<ProbeResult> probe(Provider provider, {String? keyId, String? model, ChainNode? node, String? draftKey, AiCancel? cancel}) {
    probes.add((provider: provider.copy(), keyId: keyId, draftKey: draftKey, model: node?.modelId ?? model, cancel: cancel));
    return probeReply ?? (throw StateError('Unexpected probe request'));
  }
}

class _UiConfig extends ChangeNotifier implements AiConfig {
  _UiConfig(this._stored, this.health) : gateway = _UiGateway(_stored) {
    _stored.addListener(notifyListeners);
  }

  final AiConfig _stored;
  @override
  final _UiGateway gateway;
  @override
  final HealthBook health;

  @override
  AiSettings get settings => _stored.settings;
  @override
  bool get ready => _stored.ready;
  @override
  Iterable<String> get allSecrets => _stored.allSecrets;
  @override
  Provider? providerOf(String id) => _stored.providerOf(id);
  @override
  List<KeyEntry> keysOf(String providerId) => _stored.keysOf(providerId);
  @override
  bool hasUsableKey(String providerId) => _stored.hasUsableKey(providerId);
  @override
  void addProvider(Provider provider) => _stored.addProvider(provider);
  @override
  void patchProvider(String providerId, void Function(Provider) patch) => _stored.patchProvider(providerId, patch);
  @override
  KeyEntry addKey(String providerId, {required String label, required String secret, bool enabled = true}) =>
      _stored.addKey(providerId, label: label, secret: secret, enabled: enabled);
  @override
  void patchKey(String providerId, String keyId, {String? label, String? secret, bool? enabled}) =>
      _stored.patchKey(providerId, keyId, label: label, secret: secret, enabled: enabled);
  @override
  void removeKey(String providerId, String keyId) => _stored.removeKey(providerId, keyId);
  @override
  void addChainNode(String providerId, String modelId) => _stored.addChainNode(providerId, modelId);

  @override
  void dispose() {
    _stored.removeListener(notifyListeners);
    health.dispose();
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

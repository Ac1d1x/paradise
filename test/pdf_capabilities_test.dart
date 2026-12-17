import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/registry.dart';
import 'package:paradise/data/ai/schema.dart';
import 'package:paradise/data/ai_config.dart';
import 'package:paradise/data/backup/backup_module.dart';
import 'package:paradise/l10n/x.dart';
import 'package:paradise/ui/ai/provider_editor_page.dart';
import 'package:paradise/ui/ai_model_picker.dart';
import 'package:paradise/ui/tg_cells.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _restore(Map<String, List<String>?> inputs, {int version = 3}) {
  final cache = jsonEncode({
    'v': version,
    'at': DateTime.now().millisecondsSinceEpoch,
    'data': {
      'gateway': {
        'models': {
          for (final entry in inputs.entries)
            entry.key: {
              'attachment': true,
              if (entry.value != null) 'modalities': {'input': entry.value},
            }
        }
      }
    },
  });
  AiRegistryCache.reader = () => cache;
  restoreCatalog();
}

ModelCaps _caps(ModelEntry model,
    {ApiProtocol protocol = ApiProtocol.openaiChat, bool relay = false}) {
  final provider = Provider(
      id: 'gateway',
      protocol: protocol,
      relay: relay,
      baseUrl: 'https://gateway.example/v1',
      models: [model]);
  return capsOf(
      AiGatewaySettings(providers: [provider]), provider.id, model.id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    AiRegistryCache.reader = null;
    AiRegistryCache.writer = null;
    resetCatalog();
  });

  test('v3 catalog reads image and PDF independently on every wire protocol',
      () {
    _restore({
      'both': ['text', 'image', 'pdf'],
      'picture': ['text', 'image'],
      'paper': ['text', 'pdf'],
      'plain': ['text'],
      'legacy': null,
    });
    for (final protocol in ApiProtocol.values) {
      ModelCaps route(String id) =>
          _caps(ModelEntry(id: id), protocol: protocol, relay: true);
      expect(route('both').pdf, isTrue);
      expect(route('both').vision, isTrue);
      expect(route('picture').vision, isTrue);
      expect(route('picture').pdf, isFalse);
      expect(route('paper').vision, isFalse);
      expect(route('paper').pdf, isTrue);
      expect(route('plain').any, isFalse);
      expect(route('legacy').vision, isTrue);
      expect(route('legacy').pdf, isFalse);
    }
  });

  testWidgets(
      'editor displays catalog capability and persists a manual opt-out',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    final config = await AiConfig.load();
    addTearDown(config.dispose);
    config.upsertProvider(const Provider(
        id: 'gateway', name: 'Gateway', models: [ModelEntry(id: 'gpt-4o')]));
    await t.binding.setSurfaceSize(const Size(600, 1500));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(AiScope(
        config: config,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ProviderEditorPage(providerId: 'gateway'),
        )));
    await t.pumpAndSettle();
    await t.tap(find.text('gpt-4o'));
    await t.pumpAndSettle();
    final toggle = find.widgetWithText(TgCheckCell, 'PDF input');
    expect(t.widget<TgCheckCell>(toggle).value, isTrue);
    await t.tap(find.text('PDF input'));
    await t.pumpAndSettle();
    expect(t.widget<TgCheckCell>(toggle).value, isFalse);
    final reloaded = await AiConfig.load();
    addTearDown(reloaded.dispose);
    expect(capsOf(reloaded.settings, 'gateway', 'gpt-4o').pdf, isFalse);
  });

  test('v2 catalog is ignored even when fresh', () {
    _restore({
      'stale': ['image', 'pdf']
    }, version: 2);
    expect(_caps(const ModelEntry(id: 'stale')).any, isFalse);
  });

  test('explicit PDF choices survive JSON, catalog data and model list refresh',
      () {
    _restore({
      'both': ['image', 'pdf'],
      'plain': ['text']
    });
    for (final enabled in [true, false]) {
      final id = enabled ? 'plain' : 'both';
      final manual = ModelEntry.fromJson({'id': id, 'pdf': enabled});
      final saved =
          ModelEntry.fromJson(manual.copyWith(name: 'custom').toJson());
      final provider = Provider(id: 'gateway', models: [saved]);
      final refreshed =
          mergeModels(provider, [ModelEntry(id: id, source: ModelSource.api)]);
      expect(_caps(refreshed.single).pdf, enabled);
      expect(refreshed.single.toJson()['pdf'], enabled);
    }
  });

  test('automatic capability follows changes to the catalog', () {
    _restore({
      'changing': ['image', 'pdf']
    });
    final model = enrich(const ModelEntry(id: 'changing'), 'gateway');
    expect(_caps(model).pdf, isTrue);
    _restore({
      'changing': ['image']
    });
    expect(_caps(ModelEntry.fromJson(model.toJson())).pdf, isFalse);
    expect(_caps(model).pdf, isFalse);
  });

  test('offline PDF entries work on gateway domains without broad ID guesses',
      () {
    for (final id in [
      'gpt-4o',
      'gpt-4.1',
      'gpt-5',
      'claude-3-5-sonnet-20241022',
      'claude-sonnet-4-5',
      'gemini-2.5-pro',
      'gemini-3-flash-preview'
    ]) {
      expect(_caps(ModelEntry(id: id)).pdf, isTrue, reason: id);
    }
    for (final id in [
      'auto',
      'qwen/qwen3-vl-30b-a3b-instruct',
      'gemini-2.5-flash-image',
      'gpt-5-unknown'
    ]) {
      expect(_caps(ModelEntry(id: id, vision: true)).pdf, isFalse, reason: id);
    }
  });

  test('older preferences and v2 archives keep image-only settings readable',
      () async {
    final legacy = {
      'providers': [
        {
          'id': 'old',
          'protocol': 'openai-responses',
          'models': [
            {'id': 'custom', 'vision': true}
          ]
        }
      ]
    };
    SharedPreferences.setMockInitialValues(
        {'ai.gateway.v1': jsonEncode(legacy)});
    final config = await AiConfig.load();
    addTearDown(config.dispose);
    expect(config.loadReliable, isTrue);
    expect(capsOf(config.settings, 'old', 'custom').pdf, isFalse);
    final bytes = buildJsonBackupArchive(
        document: BackupDoc(
            version: 2,
            appVersion: '1.13.0',
            exportedAt: DateTime.utc(2026),
            chats: [],
            personas: [],
            stickers: null,
            memory: null,
            human: null,
            tasks: null,
            settings: {},
            ai: legacy),
        assets: [],
        missing: []);
    final report = BackupReport();
    config.importBackup(parseJsonBackupArchive(bytes).document, report,
        overwrite: true);
    expect(report.warnings, isEmpty);
    expect(report.ai, isTrue);
    final caps = capsOf(config.settings, 'old', 'custom');
    expect(caps.vision, isTrue);
    expect(caps.pdf, isFalse);
  });
}

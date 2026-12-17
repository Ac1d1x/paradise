import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/speech.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/ai/schema.dart';
import '../data/speech_config.dart';
import '../l10n/x.dart';
import 'ai_model_picker.dart' show AiScope;
import 'ai_widgets.dart';
import 'tg_cells.dart';

/// The voice module's own settings page.
///
/// It is a top level entry rather than a section under the AI list because it
/// configures a different thing: the AI list is a fallback chain that answers
/// messages, this is the one endpoint that turns a line of text into audio.
/// Keeping them apart is what lets a user hear their character talk without
/// first inventing a chat provider for it.
void openSpeechSettings(BuildContext context) {
  Navigator.of(context).push(TgRoute(builder: (_) => const SpeechPage()));
}

class SpeechPage extends StatelessWidget {
  const SpeechPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cfg = SpeechScope.of(context);
    final l = context.l;
    final p = context.p;

    return TgSettingsPage(
      title: l.speechTitle,
      builder: (context, _) => ListView(
        physics: const ClampingScrollPhysics(),
        padding: EdgeInsets.only(
          top: 12,
          bottom: MediaQuery.paddingOf(context).bottom + 32,
        ),
        children: [
          TgSection(
            header: l.speechEngineHeader,
            children: [
              TgTextCell(
                icon: Ic.mute,
                title: l.profileOff,
                value: cfg.engine == TtsEngine.off ? l.profileOn : null,
                onTap: () => cfg.setEngine(TtsEngine.off),
              ),
              TgTextCell(
                icon: Ic.unmute,
                title: l.speechEngineSystem,
                subtitle: l.voiceImageEngineSystemSub,
                value: cfg.engine == TtsEngine.system ? l.profileOn : null,
                onTap: () => cfg.setEngine(TtsEngine.system),
              ),
              TgTextCell(
                icon: Ic.globe,
                title: l.speechEngineApi,
                subtitle: l.voiceImageEngineApiSub,
                value: cfg.engine == TtsEngine.api ? l.profileOn : null,
                divider: false,
                onTap: () => cfg.setEngine(TtsEngine.api),
              ),
            ],
          ),
          TgSection(
            footer: l.speechEngineFooter,
            children: [
              TgTextCell(
                icon: Ic.music,
                title: l.voiceImageAutoSpeak,
                value: switch (cfg.autoSpeak) {
                  AutoSpeak.off => l.profileOff,
                  AutoSpeak.voiceOnly => l.speechVoiceOnly,
                  AutoSpeak.all => l.speechAll,
                },
                onTap: () async {
                  final mode = await showAiSelect<AutoSpeak>(
                    context,
                    title: l.voiceImageAutoSpeak,
                    value: cfg.autoSpeak,
                    options: [
                      (value: AutoSpeak.off, label: l.profileOff, sub: null),
                      (value: AutoSpeak.voiceOnly, label: l.speechVoiceOnly, sub: null),
                      (value: AutoSpeak.all, label: l.speechAll, sub: null),
                    ],
                  );
                  if (mode != null) cfg.setAutoSpeak(mode);
                },
              ),
              TgCheckCell(
                icon: Ic.unmute,
                title: l.speechBubbles,
                value: cfg.voiceBubbles,
                onChanged: cfg.setVoiceBubbles,
                divider: false,
              ),
            ],
          ),
          TgExpandable.list(
            expanded: cfg.engine == TtsEngine.api,
            children: [
              TgSection(
                header: l.speechEndpointHeader,
                footer: l.speechEndpointFooter,
                children: [
                  TgTextCell(
                    icon: Ic.link,
                    title: l.speechBaseUrl,
                    subtitle: cfg.baseUrl.isEmpty ? l.speechBaseUrlHint : cfg.baseUrl,
                    onTap: () => _edit(context, l.speechBaseUrl, cfg.baseUrl, l.speechBaseUrlHint, cfg.setBaseUrl),
                  ),
                  TgTextCell(
                    icon: Ic.key,
                    title: l.speechApiKey,
                    subtitle: cfg.apiKey.isEmpty ? l.speechApiKeyHint : _mask(cfg.apiKey),
                    onTap: () => _edit(context, l.speechApiKey, cfg.apiKey, l.speechApiKeyHint, cfg.setApiKey, obscure: true),
                  ),
                  TgTextCell(
                    icon: Ic.lock,
                    title: l.speechAuthStyle,
                    subtitle: _authLabel(cfg.authStyle, l),
                    onTap: () => _pickAuth(context, cfg),
                  ),
                  TgTextCell(
                    icon: Ic.ai,
                    title: l.speechModel,
                    subtitle: cfg.model,
                    onTap: () => _pickModel(context, cfg),
                    divider: false,
                  ),
                ],
              ),
              TgSection(
                header: l.speechVoiceHeader,
                footer: l.speechVoiceFooter,
                children: [
                  TgTextCell(
                    icon: Ic.unmute,
                    title: l.speechVoice,
                    subtitle: cfg.voice,
                    onTap: () => _pickVoice(context, cfg),
                  ),
                  TgTextCell(
                    icon: Ic.music,
                    title: l.speechSpeed,
                    subtitle: '${cfg.speed}x',
                    onTap: () => _pickSpeed(context, cfg),
                  ),
                  TgTextCell(
                    icon: Ic.textSize,
                    title: l.speechInstructions,
                    subtitle: cfg.instructions.isEmpty ? l.speechInstructionsHint : cfg.instructions,
                    divider: false,
                    onTap: () => _edit(context, l.speechInstructions, cfg.instructions, l.speechInstructionsHint, cfg.setInstructions, maxLines: 4),
                  ),
                ],
              ),
              TgExpandable(
                expanded: !cfg.apiReady,
                child: TgSection(children: [
                  TgTextCell(
                    icon: Ic.info,
                    title: l.speechNotReady,
                    color: p.danger,
                    divider: false,
                  ),
                ]),
              ),
              TgSection(children: [
                TgTextCell(
                  icon: Ic.trash,
                  title: l.speechClear,
                  color: p.danger,
                  divider: false,
                  onTap: () => _confirmClear(context, cfg),
                ),
              ]),
            ],
          ),
          TgExpandable(
            expanded: cfg.engine == TtsEngine.system,
            child: TgSection(
              header: l.speechDeviceHeader,
              footer: l.speechDeviceFooter,
              children: [
                TgTextCell(
                  icon: Ic.music,
                  title: l.speechSpeed,
                  subtitle: '${cfg.speed}x',
                  onTap: () => _pickSpeed(context, cfg),
                ),
                TgTextCell(
                  icon: Ic.unmute,
                  title: l.speechTest,
                  subtitle: l.speechTestSub,
                  divider: false,
                  onTap: () => _test(context, cfg),
                ),
              ],
            ),
          ),
          TgExpandable(
            expanded: cfg.engine == TtsEngine.api,
            child: TgSection(children: [
              TgTextCell(
                icon: Ic.unmute,
                title: l.speechTest,
                subtitle: l.speechTestSub,
                divider: false,
                onTap: () => _test(context, cfg),
              ),
            ]),
          ),
        ],
      ),
    );
  }

  static String _mask(String key) {
    if (key.length <= 8) return '••••';
    return '${key.substring(0, 4)}••••${key.substring(key.length - 4)}';
  }

  static String _authLabel(AuthMode a, AppLocalizations l) => switch (a) {
        AuthMode.bearer => l.speechAuthBearer,
        AuthMode.xApiKey => l.speechAuthXApiKey,
        AuthMode.queryKey => l.speechAuthQuery,
        AuthMode.customHeader => l.speechAuthBearer,
      };

  Future<void> _edit(
    BuildContext context,
    String title,
    String initial,
    String hint,
    void Function(String) save, {
    bool obscure = false,
    int maxLines = 1,
  }) async {
    final v = await showTgInput(context, title: title, initial: initial, hint: hint, obscure: obscure, maxLines: maxLines);
    if (v == null) return;
    save(v);
  }

  Future<void> _pickAuth(BuildContext context, SpeechConfig cfg) async {
    final l = context.l;
    final v = await showAiSelect<String>(
      context,
      title: l.speechAuthStyle,
      value: authModeWire(cfg.authStyle),
      options: [
        (value: 'bearer', label: l.speechAuthBearer, sub: null),
        (value: 'x-api-key', label: l.speechAuthXApiKey, sub: null),
        (value: 'query-key', label: l.speechAuthQuery, sub: null),
      ],
    );
    if (v == null) return;
    cfg.setAuthStyle(authModeOf(v));
  }

  Future<void> _pickModel(BuildContext context, SpeechConfig cfg) async {
    final l = context.l;
    final v = await showTgInput(context, title: l.speechModel, initial: cfg.model, hint: 'tts-1');
    if (v == null) return;
    cfg.setModel(v);
  }

  Future<void> _pickVoice(BuildContext context, SpeechConfig cfg) async {
    final l = context.l;
    final typed = TextEditingController(text: cfg.voice);
    final v = await showTgDialog<String>(
      context,
      title: l.speechVoice,
      message: l.speechVoicePickSub,
      content: TgEditCell(controller: typed, hint: 'alloy'),
      actions: [DialogAction(l.actionCancel, null), DialogAction(l.actionSave, '__save__')],
    );
    if (v == null) return;
    cfg.setVoice(typed.text);
  }

  Future<void> _pickSpeed(BuildContext context, SpeechConfig cfg) async {
    final l = context.l;
    final v = await showAiSelect<double>(
      context,
      title: l.speechSpeed,
      value: cfg.speed,
      options: [for (final s in const [0.75, 1.0, 1.25, 1.5, 2.0]) (value: s, label: '${s}x', sub: null)],
    );
    if (v == null) return;
    cfg.setSpeed(v);
  }

  Future<void> _confirmClear(BuildContext context, SpeechConfig cfg) async {
    final l = context.l;
    final ok = await showTgDialog<bool>(
      context,
      title: l.speechClear,
      message: l.speechClearMessage,
      actions: [DialogAction(l.actionCancel, false), DialogAction(l.actionClear, true, danger: true)],
    );
    if (ok != true) return;
    cfg.clear();
  }

  Future<void> _test(BuildContext context, SpeechConfig cfg) async {
    final l = context.l;
    if (!cfg.ready) {
      showBulletin(context, l.speechNotReady);
      return;
    }
    final v = await showTgInput(context, title: l.speechTest, initial: l.speechTestLine, hint: l.speechTestLine);
    if (!context.mounted || v == null || v.trim().isEmpty) return;
    try {
      await SpeechService.instance.speak(
        v.trim(),
        engine: cfg.engine,
        endpoint: cfg.engine == TtsEngine.api && cfg.baseUrl.isNotEmpty
            ? TtsEndpoint(provider: cfg.endpoint, apiKey: cfg.apiKey,
                gateway: context.getInheritedWidgetOfExactType<AiScope>()?.notifier?.gateway)
            : null,
        voice: cfg.engine == TtsEngine.api ? cfg.voice : '',
        model: cfg.model,
        speed: cfg.speed,
        instructions: cfg.instructions,
      );
    } catch (e) {
      if (context.mounted) showBulletin(context, '${l.speechTestFailed}$e');
    }
  }
}

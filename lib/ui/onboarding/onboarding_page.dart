import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';

import '../../core/anim.dart';
import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/backup/backup_module.dart';
import '../../data/recall/recall_settings.dart';
import '../../data/store.dart';
import '../../l10n/x.dart';
import '../dialogs_page.dart';
import '../human_widgets.dart' show HLive;
import '../tg_cells.dart';
import 'common.dart';
import 'step_model.dart';
import 'step_personas.dart';
import 'step_privacy.dart';
import 'step_self.dart';

// First-run wizard, laid out one to one after Telegram Android's IntroActivity
// (the "Start Messaging" intro), minus its OpenGL illustration so no artwork
// is copied:
//
// - no top bar: the pages swipe, the dots sit under the content, the pill
//   button sits in the bottom quarter. Back is swipe-right / system back.
// - titles are 26sp bold centred, messages 15sp centred, the dots are 5dp on
//   an 11dp pitch with the selected one stretching while scrolling.
// - the bottom pill is 48dp, 16dp margins, capped at 320dp, accent gradient.
// - the small centred link above the button (TG's "Continue in …" slot) is
//   Skip, or Not-now on the privacy step. The sun slot top-right toggles day
//   / night, like TG's theme icon on its intro.
//
// Lives on [store.onboarded]: the last step flips the flag, the MaterialApp
// rebuilds and the dialog list is simply what home is now.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

/// The first-run flow groups setup by purpose in five short pages.
List<OnboardingStep> buildSteps() => [
      OnboardingStep(skippable: false, build: (c, flow) => buildPrivacyStep().build(c, flow)),
      buildModelStep(),
      buildSelfStep(),
      OnboardingStep(
        title: (l) => l.onboardHumanTitle,
        body: (l) => l.onboardHumanBody,
        build: (c, flow) => const _CoreExperience(),
      ),
      buildPersonasStep(),
    ];

class _OnboardingPageState extends State<OnboardingPage> implements OnboardingFlow {
  final PageController _pager = PageController();
  int _index = 0;
  late final List<OnboardingStep> _steps = buildSteps();
  final Set<String> _pickedPersonas = {};

  @override
  void initState() {
    super.initState();
    // Fresh install (or wiped data) with a backup on the device: offer the
    // restore before the wizard starts instead of letting the user rebuild
    // everything by hand. Runs after first frame so the page is up behind
    // the dialog.
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerRestore());
  }

  /// Reads the auto backup and offers a merge-import. Declining just starts
  /// the wizard; the backup file is left alone either way.
  Future<void> _offerRestore() async {
    final store = context.store;
    if (store.chats.isNotEmpty || store.personas.isNotEmpty || !mounted) return;
    final raw = await store.readAutoBackup();
    if (raw == null) {
      // A backup can exist yet be unreadable to a fresh install: Android keeps
      // the file the old install wrote in Download/Paradise but may refuse to
      // hand its bytes to a new signing identity without the user tapping it.
      if (!await store.hasAutoBackupFile() || !mounted) return;
      final pick = await showTgDialog<bool>(
        context,
        title: context.l.autoBackupRestoreTitle,
        message: context.l.autoBackupPickMessage,
        actions: [
          DialogAction(context.l.actionCancel, false),
          DialogAction(context.l.autoBackupPickAction, true),
        ],
      );
      if (pick != true || !mounted) return;
      final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['zip']);
      final path = picked.firstOrNull?.path;
      if (path == null || !mounted) return;
      try {
        await _runRestore(await File(path).readAsBytes());
      } catch (_) {
        if (mounted) showBulletin(context, context.l.autoBackupRestoreFailed);
      }
      return;
    }
    await _runRestore(raw);
  }

  /// Parses the v2 archive timestamp, confirms, imports, and lands on dialogs.
  Future<void> _runRestore(Uint8List bytes) async {
    if (!mounted) return;
    final store = context.store;
    final l = context.l;
    var when = '';
    try {
      final at = readBackupExportedAt(bytes);
      if (at != null) {
        String p(int v) => v.toString().padLeft(2, '0');
        when = '${at.year}-${p(at.month)}-${p(at.day)} ${p(at.hour)}:${p(at.minute)}';
      }
    } catch (_) {
      // unreadable doc: still offer it, the import dialog says what failed
    }
    final ok = await showTgDialog<bool>(
      context,
      title: l.autoBackupRestoreTitle,
      message: l.autoBackupRestoreMessage(when),
      actions: [
        DialogAction(l.actionCancel, false),
        DialogAction(l.autoBackupRestoreAction, true),
      ],
    );
    if (ok != true || !mounted) return;
    try {
      await store.importBackupArchive(bytes, overwrite: false);
      store.setOnboarded(true);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        TgRoute(builder: (_) => const DialogsPage()),
        (route) => false,
      );
      if (mounted) showBulletin(context, l.autoBackupRestored);
    } catch (_) {
      if (mounted) showBulletin(context, l.autoBackupRestoreFailed);
    }
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  @override
  Store get store => context.store;

  bool get _last => _index == _steps.length - 1;

  @override
  void next() {
    if (_last) {
      _finish();
      return;
    }
    _go(_index + 1);
  }

  @override
  void back() {
    if (_index > 0) _go(_index - 1);
  }

  @override
  void toEnd() => _go(_steps.length - 1);

  @override
  Set<String> get pickedPersonas => _pickedPersonas;

  @override
  void togglePersona(String id) => setState(() {
        if (!_pickedPersonas.add(id)) _pickedPersonas.remove(id);
      });

  void _go(int index) {
    setState(() => _index = index);
    _pager.animateToPage(index, duration: const Duration(milliseconds: 260), curve: TgCurves.easeOut);
  }

  void _finish() {
    createPickedChats(store, _pickedPersonas, context.l);
    store.setOnboarded(true);
    // Changing MaterialApp.home does not replace the route that is already on
    // the stack, so the wizard would sit there forever. Navigate explicitly and
    // clear the stack so back cannot return to it.
    Navigator.of(context).pushAndRemoveUntil(
      TgRoute(builder: (_) => const DialogsPage()),
      (route) => false,
    );
  }

  @override
  void finishWithImportedChat() {
    store.setOnboarded(true);
    Navigator.of(context).pushAndRemoveUntil(
      TgRoute(builder: (_) => const DialogsPage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final step = _steps[_index];
    // Only the privacy step is non-skippable; its Agree owns the pill and its
    // decline borrows the link slot above it.
    final privacy = !step.skippable;
    final mainLabel = privacy ? l.onboardPrivacyAgree : (_last ? l.onboardStart : l.onboardNext);
    return PopScope(
      // Swiped past page zero there is somewhere to go back to; on page zero
      // the system back exits first-run.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _index > 0) back();
      },
      child: ColoredBox(
        color: p.bg,
        child: SafeArea(
          child: LayoutBuilder(builder: (context, box) {
            // TG centres the button in the bottom quarter: link (30) + gap
            // (30) + button (48) = 108 centred in a quarter, the rest is the
            // air above and below.
            final quarter = (box.maxHeight * 0.25).clamp(150.0, 230.0);
            final side = ((quarter - 108) / 2).clamp(14.0, 64.0);
            return OnboardingScope(
              flow: this,
              child: Column(children: [
                // TG's theme slot, top-right. One static moon, no animation.
                const SizedBox(
                  height: 56,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _ThemeToggle(),
                  ),
                ),
                Expanded(
                  child: PageView(
                    physics: _index == 0 ? const NeverScrollableScrollPhysics() : null,
                    controller: _pager,
                    onPageChanged: (i) {
                      if (i != _index) setState(() => _index = i);
                    },
                    children: [
                      for (final s in _steps) _StepBody(step: s, flow: this),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                StepDots(count: _steps.length, controller: _pager, index: _index),
                SizedBox(height: side),
                // TG's "Continue in …" slot: Skip, or Not-now on privacy.
                SizedBox(
                  height: 30,
                  child: Center(
                    child: Tap(
                      scale: .94,
                      onTap: () => privacy ? showPrivacyDeclineDialog(context) : _finish(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        child: Text(privacy ? l.onboardPrivacyDecline : l.onboardSkip,
                            style: TextStyle(color: privacy ? p.subtitle : p.accent, fontSize: 16, decoration: TextDecoration.none)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 30),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: TgIntroButton(label: mainLabel, onTap: next),
                    ),
                  ),
                ),
                SizedBox(height: side),
              ]),
            );
          }),
        ),
      ),
    );
  }
}

class _CoreExperience extends StatelessWidget {
  const _CoreExperience();

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
        children: [
          HLive(
            builder: (context, human, _) => TgSection(children: [
              TgCheckCell(
                title: context.l.humanPromptEnabled,
                subtitle: context.l.humanPromptEnabledSub,
                icon: Ic.smile,
                value: human.settings.promptEnabled,
                onChanged: (value) {
                  human.settings.promptEnabled = value;
                  human.changed(settings: true);
                },
              ),
              TgCheckCell(
                title: context.l.humanSplitEnabled,
                subtitle: context.l.humanSplitEnabledSub,
                icon: Ic.chats,
                value: human.settings.splitEngineEnabled,
                onChanged: (value) {
                  human.settings.splitEngineEnabled = value;
                  human.changed(settings: true);
                },
              ),
              TgCheckCell(
                title: context.l.humanToolsEnabled,
                subtitle: context.l.humanToolsEnabledSub,
                icon: Ic.gear,
                value: human.settings.toolsEnabled,
                onChanged: (value) {
                  human.settings.toolsEnabled = value;
                  human.changed(settings: true);
                },
                divider: false,
              ),
            ]),
          ),
          const SizedBox(height: 12),
          const _VectorExperience(),
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: context.store.workspace,
            builder: (context, _) {
              final workspace = context.store.workspace;
              return TgSection(children: [
                TgCheckCell(
                  title: context.l.onboardWsTools,
                  icon: Ic.terminal,
                  value: workspace.toolsEnabled,
                  onChanged: workspace.setToolsEnabled,
                ),
                TgCheckCell(
                  title: context.l.onboardWsConfirm,
                  icon: Ic.check2,
                  value: workspace.confirmWrites,
                  onChanged: workspace.setConfirmWrites,
                  divider: false,
                ),
              ]);
            },
          ),
        ],
      );
}

class _VectorExperience extends StatelessWidget {
  const _VectorExperience();

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final settings = store.recallSettings;
    return TgSection(
      children: [
        TgCheckCell(
          title: context.l.onboardVectorTitle,
          subtitle: context.l.onboardVectorSubtitle,
          icon: Ic.search,
          value: settings.hybridEnabled,
          onChanged: (enabled) => store.setRecallSettings(settings.copyWith(
            retrievalMode: enabled
                ? RecallRetrievalMode.hybrid
                : RecallRetrievalMode.lexical,
          )),
          divider: false,
        ),
      ],
    );
  }
}

/// One page of the pager: the shared 26sp / 15sp header when the step has one
/// (brand paints its own), then the scrollable step content.
class _StepBody extends StatelessWidget {
  const _StepBody({required this.step, required this.flow});

  final OnboardingStep step;
  final OnboardingFlow flow;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final title = step.title?.call(l);
    final body = step.body?.call(l);
    return Column(children: [
      if (title != null || body != null) StepHeader(title: title ?? '', body: body ?? ''),
      Expanded(
        child: Padding(padding: const EdgeInsets.only(top: 16), child: step.build(context, flow)),
      ),
    ]);
  }
}

/// TG's intro theme icon, static: moon, day / night on tap.
class _ThemeToggle extends StatelessWidget {
  const _ThemeToggle();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: context.store,
      builder: (context, _) {
        final st = context.store;
        return Tap(
          scale: .88,
          onTap: () => st.setDark(!st.dark),
          child: SizedBox(
            width: 64,
            height: 64,
            child: Center(
              child: TgIcon(Ic.moon, color: context.p.icon, size: 26, stroke: 1.8),
            ),
          ),
        );
      },
    );
  }
}

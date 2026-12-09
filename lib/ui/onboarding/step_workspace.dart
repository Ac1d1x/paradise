import 'package:flutter/widgets.dart';

import '../../core/ui_kit.dart';
import '../../data/store.dart';
import '../../l10n/x.dart';
import '../tg_cells.dart';
import 'common.dart';

/// Step 5: the workspace switches.
///
/// The Linux environment is bundled and prepared on first use, so onboarding
/// no longer offers a download. Keeping the step focused on the switches also
/// avoids asking the user to make a storage decision before they have a
/// workspace.
OnboardingStep buildWorkspaceStep() => OnboardingStep(
      title: (l) => l.onboardWsTitle,
      body: (l) => l.onboardWsBody,
      build: (c, flow) => const _WorkspaceBody(),
    );

class _WorkspaceBody extends StatelessWidget {
  const _WorkspaceBody();

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    // The switches write to WorkspaceStore, which is its own notifier. Without
    // this ListenableBuilder the row never repaints and the toggle reads dead.
    return ListenableBuilder(
      listenable: context.store.workspace,
      builder: (context, _) {
        final ws = context.store.workspace;
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
          children: [
            TgSection(
              children: [
                TgCheckCell(
                  title: l.onboardWsTools,
                  icon: Ic.terminal,
                  value: ws.toolsEnabled,
                  onChanged: ws.setToolsEnabled,
                ),
                TgCheckCell(
                  title: l.onboardWsConfirm,
                  icon: Ic.check2,
                  value: ws.confirmWrites,
                  onChanged: ws.setConfirmWrites,
                  divider: false,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

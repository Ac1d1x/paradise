import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/ui_kit.dart';
import '../data/human/human_models.dart';
import '../data/store.dart';
import '../data/tool_center.dart' show kCompanionTools;
import '../l10n/x.dart';
import 'human_data_pages.dart';
import 'human_widgets.dart';
import 'tg_cells.dart';
import 'tool_descriptions.dart';
import 'tool_toggle_cell.dart';

void openHumanSettings(BuildContext c) => hOpen(c, const HumanSettingsPage());

/// First screen: clean master controls, feel presets, proactive & data links.
class HumanSettingsPage extends StatelessWidget {
  const HumanSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HPage(
      title: l.humanTitle,
      body: (c, h, p) {
        final s = h.settings;
        final activePreset = presetOf(s);
        const waits = [0, 1000, 1500, 2500];
        void set(void Function() f) {
          f();
          h.changed(settings: true);
        }

        String presetTitle(HumanPreset preset) => switch (preset) {
              HumanPreset.natural => l.humanPresetNatural,
              HumanPreset.crisp => l.humanPresetCrisp,
              HumanPreset.gentle => l.humanPresetGentle,
              HumanPreset.custom => l.humanPresetCustom,
            };
        String presetSub(HumanPreset preset) => switch (preset) {
              HumanPreset.natural => l.humanPresetNaturalSub,
              HumanPreset.crisp => l.humanPresetCrispSub,
              HumanPreset.gentle => l.humanPresetGentleSub,
              HumanPreset.custom => l.humanPresetCustomSub,
            };

        return [
          TgSection(footer: l.humanFooter, children: [
            TgCheckCell(
              title: l.humanPromptEnabled,
              subtitle: l.humanPromptEnabledSub,
              icon: Ic.ai,
              value: s.promptEnabled,
              onChanged: (v) => set(() => s.promptEnabled = v),
            ),
            TgCheckCell(
              title: l.humanSplitEnabled,
              subtitle: l.humanSplitEnabledSub,
              icon: Ic.gear,
              value: s.splitEngineEnabled,
              onChanged: (v) => set(() => s.splitEngineEnabled = v),
            ),
            TgCheckCell(
              title: l.humanToolsIndependent,
              subtitle: l.humanToolsIndependentSub,
              icon: Ic.list,
              value: s.toolsEnabled,
              divider: false,
              onChanged: (v) => set(() => s.toolsEnabled = v),
            ),
            TgTextCell(
              title: l.humanAdvancedRow,
              subtitle: l.humanAdvancedSub,
              icon: Ic.gear,
              divider: false,
              onTap: () => hOpen(c, const HumanAdvancedPage()),
            ),
          ]),
          TgExpandable(
            expanded: s.promptEnabled,
            child: TgSection(
              header: l.humanQuickHeader,
              footer: l.humanQuickFooter,
              children: [
                for (final preset in HumanPreset.values
                    .where((value) => value != HumanPreset.custom))
                  TgTextCell(
                    title: presetTitle(preset),
                    subtitle: presetSub(preset),
                    value: activePreset == preset ? l.profileOn : null,
                    color: activePreset == preset ? p.accent : null,
                    onTap: () {
                      applyPreset(s, preset);
                      h.changed(settings: true);
                    },
                  ),
              ],
            ),
          ),
          TgExpandable(
            expanded: s.splitEngineEnabled,
            child: TgSection(
              header: l.humanBrHeader,
              footer: l.humanBrFooter,
              children: [
                TgCheckCell(
                  title: l.humanBrToggle,
                  value: s.splitBubbles,
                  onChanged: (v) => set(() => s.splitBubbles = v),
                ),
                TgTextCell(
                  title: l.humanInboundWait,
                  subtitle: l.humanInboundWaitSub,
                  value: s.inboundDebounceMs == 0
                      ? l.humanInboundOff
                      : '${(s.inboundDebounceMs / 1000).toStringAsFixed(1)}s',
                  divider: false,
                  onTap: () {
                    final at = waits.indexOf(s.inboundDebounceMs);
                    final next = waits[(at < 0 ? 2 : at + 1) % waits.length];
                    set(() => s.inboundDebounceMs = next);
                  },
                ),
              ],
            ),
          ),
          TgSection(header: l.humanDataHeader, children: [
            TgTextCell(
              title: l.humanStickersRow,
              icon: Ic.sticker,
              value: '${h.stickers.items.length}',
              onTap: () => hOpen(c, const StickerSettingsPage()),
            ),
            TgTextCell(
              title: l.humanProactive,
              icon: Ic.send,
              value: s.proactive ? l.profileOn : l.profileOff,
              onTap: () => hOpen(c, const HumanProactivePage()),
            ),
          ]),
        ];
      },
    );
  }
}

/// Second screen: fine-grained pacing, stickers, transfer cards, and
/// companion tool permissions.
class HumanAdvancedPage extends StatelessWidget {
  const HumanAdvancedPage({super.key});

  String _pct(double v) => '${(v * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final st = Store.of(context);
    return ListenableBuilder(
      listenable: st.tools,
      builder: (context, _) => HPage(
        title: l.humanAdvancedTitle,
        body: (c, h, p) {
          final s = h.settings;
          void set(void Function() f) {
            f();
            h.changed(settings: true);
          }

          Widget permCell(String name) {
            return ToolToggleCell(
              title: toolDescription(l, name) ?? name,
              toolName: name,
              enabled: st.tools.enabledFor(name),
              askBeforeUse: st.tools.askBeforeUse(name),
              moduleEnabled: s.toolsEnabled,
              onEnabledChanged: (value) => st.tools.setEnabled(name, value),
              onAskChanged: (value) => st.tools.setAskBeforeUse(name, value),
            );
          }

          return [
            TgExpandable(
              expanded: s.splitEngineEnabled,
              child: TgSection(
                  header: l.humanBrHeader,
                  footer: l.humanBrFooter,
                  children: [
                    TgCheckCell(
                      title: l.humanBrToggle,
                      value: s.splitBubbles,
                      onChanged: (v) => set(() => s.splitBubbles = v),
                    ),
                    TgTextCell(
                      title: l.humanPauseMode,
                      value: s.pauseMode == 'fixed'
                          ? l.humanPauseFixed
                          : l.humanPauseByLength,
                      onTap: () => set(() => s.pauseMode =
                          s.pauseMode == 'fixed' ? 'byLength' : 'fixed'),
                    ),
                    hSlider(
                      p,
                      l.humanBrPause,
                      s.pauseBaseMs.toDouble(),
                      100,
                      3000,
                      (v) => set(() => s.pauseBaseMs = (v / 50).round() * 50),
                      fmt: (v) => '${v.round()} ms',
                    ),
                    hSlider(
                      p,
                      l.humanReplyDelay,
                      s.replyDelayMs.toDouble(),
                      0,
                      8000,
                      (v) =>
                          set(() => s.replyDelayMs = (v / 100).round() * 100),
                      fmt: (v) => '${v.round()} ms',
                    ),
                    hSlider(
                      p,
                      l.humanInboundWait,
                      s.inboundDebounceMs.toDouble(),
                      0,
                      4000,
                      (v) => set(
                          () => s.inboundDebounceMs = (v / 100).round() * 100),
                      fmt: (v) => v <= 0
                          ? l.humanInboundOff
                          : '${(v / 1000).toStringAsFixed(1)}s',
                    ),
                  ]),
            ),
            TgExpandable(
              expanded: s.promptEnabled,
              child: TgSection(
                  header: l.humanRandomHeader,
                  footer: l.humanRandomFooter,
                  children: [
                    hSlider(
                      p,
                      l.humanPaceScale,
                      s.paceScale,
                      0.5,
                      3,
                      (v) => set(() => s.paceScale = (v * 20).round() / 20),
                      fmt: (v) => '×${v.toStringAsFixed(2)}',
                    ),
                    hSlider(
                      p,
                      l.humanTypingSpread,
                      s.jitter,
                      0,
                      0.6,
                      (v) => set(() => s.jitter = v),
                      fmt: (v) => '±${_pct(v)}',
                    ),
                    TgTextCell(
                      title: l.humanPunctStyle,
                      value: [
                        l.humanPunctNormal,
                        l.humanPunctLoose,
                        l.humanPunctMinimal
                      ][s.punct.clamp(0, 2)],
                      divider: false,
                      onTap: () => set(() => s.punct = (s.punct + 1) % 3),
                    ),
                  ]),
            ),
            TgExpandable(
              expanded: s.splitEngineEnabled,
              child: TgSection(header: l.humanStickerHeader, children: [
                hSlider(
                  p,
                  l.humanStickerFreq,
                  s.stickerFreq,
                  0,
                  1,
                  (v) => set(() => s.stickerFreq = v),
                  fmt: _pct,
                ),
                TgCheckCell(
                  title: l.humanStickerOnly,
                  value: s.stickerOnly,
                  divider: false,
                  onChanged: (v) => set(() => s.stickerOnly = v),
                ),
              ]),
            ),
            TgExpandable(
              expanded: s.toolsEnabled,
              child: TgSection(
                header: l.humanToolsHeader,
                footer: l.humanToolsFooter,
                children: [
                  TgCheckCell(
                    title: l.humanTransferCards,
                    subtitle: l.humanTransferCardsSub,
                    value: s.transferCards,
                    onChanged: (v) => set(() => s.transferCards = v),
                  ),
                  for (var i = 0; i < kCompanionTools.length; i++)
                    permCell(kCompanionTools[i]),
                ],
              ),
            ),
          ];
        },
      ),
    );
  }
}

// --------------------------------------------------------------- proactive

class HumanProactivePage extends StatelessWidget {
  const HumanProactivePage({super.key});

  String _formatFireAt(int fireAt, int now, AppLocalizations l) {
    final left = fireAt - now;
    if (left <= 0) return l.schedDue;
    final dt = DateTime.fromMillisecondsSinceEpoch(fireAt);
    final clock =
        '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return '$clock${l.listSep}${l.schedRemaining(left ~/ 60000, (left ~/ 1000) % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final st = Store.of(context);
    return HPage(
      title: l.humanProactive,
      body: (c, h, p) {
        final s = h.settings;
        final now = DateTime.now().millisecondsSinceEpoch;
        final open = h.scheduler.open();
        void set(void Function() f) {
          f();
          h.changed(settings: true);
        }

        Widget time(String title, int value, ValueChanged<int> on) => hSlider(
              p,
              title,
              value.toDouble(),
              0,
              1410,
              (v) => on((v / 30).round() * 30),
              fmt: (v) => hClock(v.round()),
            );

        String chatName(String id) =>
            st.chats.where((e) => e.id == id).firstOrNull?.persona.name ?? '?';

        return [
          TgSection(footer: l.proactiveFooter, children: [
            TgCheckCell(
              title: l.proactiveToggle,
              value: s.proactive,
              divider: false,
              onChanged: (v) => set(() => s.proactive = v),
            ),
          ]),
          TgSection(
              header: l.proactiveLimits,
              footer: l.proactiveLimitsFooter,
              children: [
                hSlider(
                  p,
                  l.proactiveMaxConsecutive,
                  s.maxConsecutive.clamp(1, 5).toDouble(),
                  1,
                  5,
                  (v) => set(() => s.maxConsecutive = v.round()),
                  fmt: (v) => '${v.round()}',
                ),
                TgCheckCell(
                  title: l.proactiveQuiet,
                  value: s.quiet,
                  divider: s.quiet,
                  onChanged: (v) => set(() => s.quiet = v),
                ),
                TgExpandable.list(
                  expanded: s.quiet,
                  children: [
                    time(l.proactiveQuietFrom, s.quietStart,
                        (v) => set(() => s.quietStart = v)),
                    time(l.proactiveQuietUntil, s.quietEnd,
                        (v) => set(() => s.quietEnd = v)),
                  ],
                ),
              ]),
          TgSection(
            header: l.proactiveRemindersHeader(open.length),
            footer: l.proactiveRemindersFooter,
            children: [
              if (open.isEmpty)
                TgTextCell(title: l.proactiveRemindersEmpty, divider: false)
              else
                for (var i = 0; i < open.length; i++)
                  TgTextCell(
                    title: chatName(open[i].chatId),
                    subtitle:
                        '${_formatFireAt(open[i].fireAt, now, l)}${open[i].urgent ? '${l.listSep}${l.schedUrgent}' : ''}\n${open[i].prompt}',
                    divider: i < open.length - 1,
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Tap(
                        scale: .85,
                        onTap: () => st.triggerTaskNow(open[i].id),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: TgIcon(Ic.send, color: p.accent, size: 22),
                        ),
                      ),
                      Tap(
                        scale: .85,
                        onTap: () {
                          h.scheduler.cancel(open[i].id);
                          h.changed(tasks: true);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: TgIcon(Ic.trash, color: p.danger, size: 22),
                        ),
                      ),
                    ]),
                  ),
            ],
          ),
        ];
      },
    );
  }
}

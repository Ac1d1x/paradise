import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/ui_kit.dart';
import '../data/human/human_models.dart';
import '../data/human/engine/proactive_queue.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../l10n/x.dart';
import 'human_data_pages.dart';
import 'human_widgets.dart';
import 'tg_cells.dart';
import 'tool_descriptions.dart';
import 'world_book_page.dart';

// Settings > Humanize. Every screen is built from the same Telegram cells the
// rest of the settings use (HeaderCell, TextCell, TextCheckCell, SlideChoose).

// ------------------------------------------------------------------ root

void openHumanSettings(BuildContext c) => hOpen(c, const HumanSettingsPage());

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
        final waits = const [0, 1000, 1500, 2500];
        void set(void Function() f) {
          f();
          h.changed();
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
              title: l.humanEnabled,
              icon: Ic.ai,
              value: s.enabled,
              onChanged: (v) => set(() => s.enabled = v),
            ),
            TgCheckCell(
              title: l.humanToolsEnabled,
              subtitle: l.humanToolsEnabledSub,
              icon: Ic.gear,
              value: s.toolsEnabled,
              divider: false,
              onChanged: (v) => set(() => s.toolsEnabled = v),
            ),
          ]),
          TgSection(header: l.humanQuickHeader, footer: l.humanQuickFooter, children: [
            for (final preset in HumanPreset.values)
              TgTextCell(
                title: presetTitle(preset),
                subtitle: presetSub(preset),
                value: activePreset == preset ? l.profileOn : null,
                color: activePreset == preset ? p.accent : null,
                onTap: () {
                  if (preset == HumanPreset.custom) {
                    hOpen(c, const HumanAdvancedPage());
                    return;
                  }
                  applyPreset(s, preset);
                  h.changed();
                },
              ),
            TgCheckCell(
              title: l.humanBrToggle,
              value: s.br,
              onChanged: (v) => set(() => s.br = v),
            ),
            TgTextCell(
              title: l.humanInboundWait,
              subtitle: l.humanInboundWaitSub,
              value: s.inboundDebounceMs == 0
                  ? l.humanInboundOff
                  : '${(s.inboundDebounceMs / 1000).toStringAsFixed(1)}s',
              onTap: () {
                final at = waits.indexOf(s.inboundDebounceMs);
                final next = waits[(at < 0 ? 2 : at + 1) % waits.length];
                set(() => s.inboundDebounceMs = next);
              },
            ),
            TgTextCell(
              title: l.humanProactive,
              icon: Ic.send,
              value: s.proactive ? l.profileOn : l.profileOff,
              onTap: () => hOpen(c, const HumanProactivePage()),
            ),
            TgTextCell(
              title: l.humanStageMode,
              subtitle: l.humanStageModeSub,
              value: s.stageMode == StageMode.personaOnly
                  ? l.humanStagePersona
                  : l.humanStageMilestone,
              divider: false,
              onTap: () => set(() => s.stageMode =
                  s.stageMode == StageMode.personaOnly
                      ? StageMode.milestone
                      : StageMode.personaOnly),
            ),
          ]),
          TgSection(header: l.humanDataHeader, children: [
            TgTextCell(title: l.humanMemoryRow, icon: Ic.list, value: '${h.memory.items.where((m) => !m.forgotten).length}', onTap: () => hOpen(c, const MemoryPage())),
            TgTextCell(title: l.humanStickersRow, icon: Ic.sticker, value: '${h.stickers.items.length}', onTap: () => hOpen(c, const StickerSettingsPage())),
            TgTextCell(title: l.humanChatsRow, icon: Ic.user, onTap: () => hOpen(c, const HumanChatsPage())),
            TgTextCell(
              title: l.humanAdvancedRow,
              subtitle: l.humanAdvancedSub,
              icon: Ic.gear,
              divider: false,
              onTap: () => hOpen(c, const HumanAdvancedPage()),
            ),
          ]),
          TgSection(children: [
            TgTextCell(title: l.humanSchedDebugRow, icon: Ic.list, divider: false, onTap: () => hOpen(c, const SchedulerDebugPage())),
          ]),
        ];
      },
    );
  }
}

// --------------------------------------------------------------- advanced

class HumanAdvancedPage extends StatefulWidget {
  const HumanAdvancedPage({super.key});
  @override
  State<HumanAdvancedPage> createState() => _AdvancedState();
}

class _AdvancedState extends State<HumanAdvancedPage> {
  final _seed = TextEditingController();

  @override
  void initState() {
    super.initState();
    final hub = Store.read(context).human!;
    _seed.text = hub.settings.seed?.toString() ?? '';
    _seed.addListener(() {
      hub.settings.seed = int.tryParse(_seed.text.trim());
      hub.save();
    });
  }

  @override
  void dispose() {
    _seed.dispose();
    super.dispose();
  }

  String _pct(double v) => '${(v * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HPage(
      title: l.humanAdvancedTitle,
      body: (c, h, p) {
        final s = h.settings;
        void set(void Function() f) {
          f();
          h.changed();
        }
        String permLabel(ToolPerm perm) => switch (perm) {
              ToolPerm.allow => l.toolPermAllow,
              ToolPerm.ask => l.toolPermAsk,
              ToolPerm.deny => l.toolPermDeny,
            };
        Widget permCell(String name, {required bool last}) {
          final perm = h.permFor(name, external: false);
          return TgTextCell(
            title: name,
            subtitle: toolDescription(l, name) ?? name,
            value: permLabel(perm),
            divider: !last,
            color: perm == ToolPerm.deny ? p.danger : null,
            onTap: () {
              h.setPerm(name, ToolPerm.values[(perm.index + 1) % 3]);
            },
          );
        }

        return [
          TgSection(header: l.humanBrHeader, footer: l.humanBrFooter, children: [
            TgCheckCell(title: l.humanBrToggle, value: s.br, onChanged: (v) => set(() => s.br = v)),
            TgTextCell(
              title: l.humanPauseMode,
              value: s.pauseMode == 'fixed'
                  ? l.humanPauseFixed
                  : l.humanPauseByLength,
              onTap: () => set(() => s.pauseMode =
                  s.pauseMode == 'fixed' ? 'byLength' : 'fixed'),
            ),
            hSlider(p, l.humanBrPause, s.brDefaultMs.toDouble(), 100, 3000, (v) => set(() => s.brDefaultMs = (v / 50).round() * 50), fmt: (v) => '${v.round()} ms'),
            hSlider(p, l.humanReplyDelay, s.replyDelayMs.toDouble(), 0, 8000, (v) => set(() => s.replyDelayMs = (v / 100).round() * 100), fmt: (v) => '${v.round()} ms'),
            hSlider(p, l.humanInboundWait, s.inboundDebounceMs.toDouble(), 0, 4000, (v) => set(() => s.inboundDebounceMs = (v / 100).round() * 100), fmt: (v) => v <= 0 ? l.humanInboundOff : '${(v / 1000).toStringAsFixed(1)}s'),
          ]),
          TgSection(header: l.humanRandomHeader, footer: l.humanRandomFooter, children: [
            hSlider(p, l.humanPaceScale, s.paceScale, 0.5, 3, (v) => set(() => s.paceScale = (v * 20).round() / 20), fmt: (v) => '×${v.toStringAsFixed(2)}'),
            hSlider(p, l.humanTypingSpread, s.randomRange, 0, 0.6, (v) => set(() => s.randomRange = v), fmt: (v) => '±${_pct(v)}'),
            TgTextCell(title: l.humanPunctStyle, value: [l.humanPunctNormal, l.humanPunctLoose, l.humanPunctMinimal][s.punct.clamp(0, 2)], onTap: () => set(() => s.punct = (s.punct + 1) % 3)),
            TgEditCell(controller: _seed, hint: l.humanSeedHint),
          ]),
          TgSection(header: l.humanRecallHeader, footer: l.humanRecallFooter, children: [
            TgCheckCell(title: l.humanRecallToggle, value: s.recall, onChanged: (v) => set(() => s.recall = v)),
            hSlider(p, l.humanRecallPerHour, s.recallPerHour.toDouble(), 0, 12, (v) => set(() => s.recallPerHour = v.round()), fmt: (v) => '${v.round()}'),
            hSlider(p, l.humanRecallWindow, s.recallWindowSec.toDouble(), 30, 600, (v) => set(() => s.recallWindowSec = (v / 30).round() * 30), fmt: (v) => '${v.round()} s'),
          ]),
          TgSection(header: l.humanStickerHeader, children: [
            hSlider(p, l.humanStickerFreq, s.stickerFreq, 0, 1, (v) => set(() => s.stickerFreq = v), fmt: _pct),
            TgCheckCell(title: l.humanAiSaveSticker, value: s.aiSaveSticker, onChanged: (v) => set(() => s.aiSaveSticker = v)),
            TgCheckCell(title: l.humanStickerOnly, value: s.stickerOnly, divider: false, onChanged: (v) => set(() => s.stickerOnly = v)),
          ]),
          TgSection(header: l.humanInteractionHeader, children: [
            TgCheckCell(title: l.humanTransferCards, subtitle: l.humanTransferCardsSub, value: s.transferCards, divider: false, onChanged: (v) => set(() => s.transferCards = v)),
          ]),
          if (s.enabled && s.toolsEnabled)
            TgSection(header: l.humanToolsHeader, footer: l.humanToolsFooter, children: [
              for (var i = 0; i < kCompanionTools.length; i++)
                permCell(kCompanionTools[i], last: i == kCompanionTools.length - 1),
            ]),
          TgSection(children: [
            TgTextCell(title: l.humanSchedDebugRow, icon: Ic.list, divider: false, onTap: () => hOpen(c, const SchedulerDebugPage())),
          ]),
        ];
      },
    );
  }
}

// --------------------------------------------------------------- proactive

class HumanProactivePage extends StatelessWidget {
  const HumanProactivePage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HPage(
      title: l.humanProactive,
      body: (c, h, p) {
        final s = h.settings;
        void set(void Function() f) {
          f();
          h.changed();
        }

        Widget time(String title, int value, ValueChanged<int> on) => hSlider(p, title, value.toDouble(), 0, 1410, (v) => on((v / 30).round() * 30), fmt: (v) => hClock(v.round()));
        return [
          TgSection(footer: l.proactiveFooter, children: [
            TgCheckCell(title: l.proactiveToggle, value: s.proactive, divider: false, onChanged: (v) => set(() => s.proactive = v)),
          ]),
          TgSection(header: l.proactiveLimits, children: [
            hSlider(p, l.proactiveMaxConsecutive, s.maxConsecutive.toDouble(), 1, 10, (v) => set(() => s.maxConsecutive = v.round()), fmt: (v) => '${v.round()}'),
            TgCheckCell(title: l.proactiveDnd, value: s.dnd, onChanged: (v) => set(() => s.dnd = v)),
            TgCheckCell(title: l.proactiveQuiet, value: s.quiet, onChanged: (v) => set(() => s.quiet = v)),
            if (s.quiet) time(l.proactiveQuietFrom, s.quietStart, (v) => set(() => s.quietStart = v)),
            if (s.quiet) time(l.proactiveQuietUntil, s.quietEnd, (v) => set(() => s.quietEnd = v)),
            TgCheckCell(title: l.proactiveUrgent, value: s.allowUrgent, divider: false, onChanged: (v) => set(() => s.allowUrgent = v)),
          ]),
          TgSection(header: l.proactiveTriggers, footer: l.proactiveTriggersFooter, children: [
            TgCheckCell(title: l.proactiveGreetMorning, value: s.greetMorning, onChanged: (v) => set(() => s.greetMorning = v)),
            if (s.greetMorning) time(l.proactiveMorningAt, s.morningAt, (v) => set(() => s.morningAt = v)),
            TgCheckCell(title: l.proactiveGreetEvening, value: s.greetEvening, onChanged: (v) => set(() => s.greetEvening = v)),
            if (s.greetEvening) time(l.proactiveEveningAt, s.eveningAt, (v) => set(() => s.eveningAt = v)),
            hSlider(p, l.proactiveIcebreak, s.icebreakDays.toDouble(), 1, 30, (v) => set(() => s.icebreakDays = v.round()), fmt: (v) => l.proactiveIcebreakUnit(v.round())),
          ]),
          TgSection(children: [
            TgTextCell(title: l.proactiveDebugPanel, icon: Ic.list, divider: false, onTap: () => hOpen(c, const SchedulerDebugPage())),
          ]),
        ];
      },
    );
  }
}

// ------------------------------------------------------------------- debug

class SchedulerDebugPage extends StatelessWidget {
  const SchedulerDebugPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final st = Store.of(context);
    return HPage(
      title: l.schedTitle,
      body: (c, h, p) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final open = h.scheduler.open();
        final recent = h.scheduler.tasks.where((t) => !t.open).toList().reversed.take(12).toList();
        String chatName(String id) => st.chats.where((e) => e.id == id).firstOrNull?.persona.name ?? '?';
        Widget task(ScheduledTask t, {bool live = true}) {
          final left = t.fireAt - now;
          final when = left <= 0 ? l.schedDue : l.schedRemaining(left ~/ 60000, (left ~/ 1000) % 60);
          return TgTextCell(
            title: '${chatName(t.chatId)} · ${proactiveWire(t.type)}',
            subtitle: '${t.id} · ${t.status.name}${live ? ' · $when' : ''}\n${l.schedCondition}: ${t.condition} · ${l.schedFailures}: ${t.failures}${t.urgent ? ' · ${l.schedUrgent}' : ''}\n${t.prompt}${t.note.isEmpty ? '' : '\n→ ${t.note}'}',
            trailing: live
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    Tap(scale: .85, onTap: () => st.triggerTaskNow(t.id), child: Padding(padding: const EdgeInsets.all(8), child: TgIcon(Ic.send, color: p.accent, size: 22))),
                    Tap(
                        scale: .85,
                        onTap: () {
                          h.scheduler.cancel(t.id, reason: 'cancelled from the debug panel');
                          h.changed();
                        },
                        child: Padding(padding: const EdgeInsets.all(8), child: TgIcon(Ic.trash, color: p.danger, size: 22))),
                  ])
                : null,
          );
        }

        String joined(List<String> l) => l.isEmpty ? L10n.current.schedEmptyLog : l.reversed.take(30).join('\n');
        return [
          TgSection(header: l.schedPending(open.length), footer: l.schedPendingFooter, children: [
            if (open.isEmpty) TgTextCell(title: l.schedEmpty, divider: false) else ...open.map(task),
          ]),
          TgSection(header: l.schedFinished, children: [
            if (recent.isEmpty) TgTextCell(title: '—', divider: false) else ...recent.map((t) => task(t, live: false)),
          ]),
          TgSection(children: [
            TgTextCell(
              title: l.schedTestTask,
              icon: Ic.plus,
              divider: false,
              onTap: () {
                if (st.chats.isEmpty) return;
                final ch = st.sorted.first;
                h.scheduler.schedule(
                    chatId: ch.id,
                    delayMs: 60000,
                    prompt: 'Debug: say hi and mention the time.',
                    type: ProactiveType.checkin);
                h.changed();
              },
            ),
          ]),
          TgSection(header: l.schedGate, children: [Padding(padding: const EdgeInsets.all(16), child: Text(joined(h.gateLog), style: hStyle(p, size: 12.5, color: p.subtitle)))]),
          TgSection(header: l.schedToolCalls, children: [Padding(padding: const EdgeInsets.all(16), child: Text(joined(h.toolLog), style: hStyle(p, size: 12.5, color: p.subtitle)))]),
        ];
      },
    );
  }
}

class HumanBackupPage extends StatelessWidget {
  const HumanBackupPage({super.key});

  /// A filename a human can sort by, instead of a millisecond count.
  static String _stamp() {
    String p(int v) => v.toString().padLeft(2, '0');
    final n = DateTime.now();
    return '${n.year}${p(n.month)}${p(n.day)}-${p(n.hour)}${p(n.minute)}';
  }

  /// Hands the document to the system save dialog.
  ///
  /// It used to be written into the app's own exports directory, which is
  /// private storage: a backup the user cannot open, cannot attach and cannot
  /// sync is not a backup. The clipboard still gets a copy, because these two
  /// documents are small and pasting one into another app is a real thing people
  /// do, but the file the dialog produces is the one that matters.
  Future<void> _export(BuildContext c, String name, String json) async {
    final l = c.l;
    unawaited(Clipboard.setData(ClipboardData(text: json)));
    try {
      final saved = await FilePicker.saveFile(
        fileName: '$name-${_stamp()}.json',
        bytes: utf8.encode(json),
        mimeType: 'application/json',
        allowedExtensions: const ['json'],
        dialogTitle: l.humanExport,
      );
      // null is the user backing out, not a failure worth a bulletin
      if (saved == null) return;
      if (c.mounted) showBulletin(c, l.humanSavedCopied);
    } catch (_) {
      if (c.mounted) showBulletin(c, l.humanCopiedClipboard);
    }
  }

  Future<String?> _read(BuildContext c, bool fromFile) async {
    if (!fromFile) return (await Clipboard.getData('text/plain'))?.text;
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['json']);
    final f = files.firstOrNull;
    if (f == null) return null;
    final path = f.path;
    if (path != null) return File(path).readAsString();
    return null;
  }

  Future<void> _import(BuildContext c, bool fromFile, int Function(String raw, bool overwrite) apply) async {
    final l = c.l;
    final raw = await _read(c, fromFile);
    if (raw == null || raw.trim().isEmpty || !c.mounted) return;
    final mode = await showTgDialog<String>(c, title: l.humanImportTitle, message: l.humanImportFooter, actions: [DialogAction(l.actionCancel, null), DialogAction(l.humanOverwrite, 'o', danger: true), DialogAction(l.humanMerge, 'm')]);
    if (mode == null || !c.mounted) return;
    try {
      final n = apply(raw, mode == 'o');
      if (c.mounted) showBulletin(c, l.humanImported(n));
    } catch (e) {
      if (c.mounted) showBulletin(c, l.humanInvalidFile);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final st = Store.of(context);
    return HPage(
      title: l.humanBackupTitle,
      body: (c, h, p) {
        Widget group(String header, String name, String Function() exp, int Function(String, bool) imp) => TgSection(header: header, children: [
              TgTextCell(title: l.humanExport, icon: Ic.share, onTap: () => _export(c, name, exp())),
              TgTextCell(title: l.humanImportFile, icon: Ic.file, onTap: () => _import(c, true, imp)),
              TgTextCell(title: l.humanImportClipboard, icon: Ic.copy, divider: false, onTap: () => _import(c, false, imp)),
            ]);
        return [
          group(l.humanStickersGroup, 'stickers', h.exportStickers, (r, o) => h.importStickers(r, overwrite: o)),
          group(l.humanMemoryGroup, 'memory', h.exportMemory, (r, o) => h.importMemory(r, overwrite: o)),
          TgSection(header: l.humanCardsGroup, footer: l.humanCardsFooter, children: [
            for (final ch in st.sorted) TgTextCell(title: ch.persona.name, icon: Ic.user, onTap: () => hOpen(c, HumanChatPage(chatId: ch.id))),
          ]),
        ];
      },
    );
  }
}

// ----------------------------------------------------------- per chat page

class HumanChatsPage extends StatelessWidget {
  const HumanChatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final st = Store.of(context);
    return HPage(
      title: l.humanChatsTitle,
      body: (c, h, p) => [
        TgSection(children: [
          for (final ch in st.sorted)
            TgTextCell(
              title: ch.persona.name,
              subtitle:
                  '${statusWire(ch.human.effective(DateTime.now().millisecondsSinceEpoch, dnd: h.settings.dnd))} · ${ch.human.stage.name}',
              leading: Avatar(name: ch.persona.emoji.isEmpty ? ch.persona.name : ch.persona.emoji, color: ch.persona.color, size: 40, path: ch.persona.avatarPath),
              onTap: () => hOpen(c, HumanChatPage(chatId: ch.id)),
            ),
        ]),
      ],
    );
  }
}

class HumanChatPage extends StatefulWidget {
  const HumanChatPage({super.key, required this.chatId});
  final String chatId;
  @override
  State<HumanChatPage> createState() => _HumanChatState();
}

class _HumanChatState extends State<HumanChatPage> {
  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final store = Store.of(context);
    final chat = store.chats.where((c) => c.id == widget.chatId).firstOrNull;
    if (chat == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) => HPage(
        title: chat.persona.name,
        body: (c, h, p) {
          final st = chat.human;
          final now = DateTime.now().millisecondsSinceEpoch;
          void set(void Function() f) {
            f();
            chat.touch();
            h.changed();
          }

          return [
            TgSection(header: l.humanChatState, footer: '${l.humanChatStage}: ${st.stage.name} · ${l.humanChatMessages}: ${st.userMsgs} · ${l.humanChatMinutes}: ${st.interactionMin}', children: [
              TgTextCell(title: l.humanChatStatus, value: statusWire(st.effective(now, dnd: h.settings.dnd)), onTap: () {
                final order = [StatusKind.online, StatusKind.away, StatusKind.dnd, StatusKind.readNoReply];
                set(() => st.status = order[(order.indexOf(st.status) + 1) % order.length]);
              }),
              TgTextCell(title: l.humanChatClearTasks, divider: false, color: p.danger, onTap: () {
                for (final t in h.scheduler.open(chatId: chat.id)) {
                  h.scheduler.cancel(t.id, reason: 'cleared by the user');
                }
                h.changed();
              }),
            ]),
            // the character card moved into the world book: what used to be
            // seven buried rows here is now a book per role, shared, keyed
            // and editable in the world book page, bound from the role's
            // own card. The row stays as the signpost to where it went.
            _cardSection(c, chat),
          ];
        },
      ),
    );
  }

  /// Where the character card went. The sheet this role plays by is a world
  /// book now, so the row names what is bound and opens the page that edits
  /// it rather than offering seven one-line fields of its own.
  Widget _cardSection(BuildContext c, Chat chat) {
    final l = c.l;
    final store = Store.of(c);
    final bound = store.worldBooks.resolve(chat.persona.worldBookIds);
    final names = bound.map((b) => b.name).join(' · ');
    return TgSection(
      header: l.humanChatCardHeader,
      footer: l.humanChatCardFooter,
      children: [
        TgTextCell(
          title: l.humanChatCardMoved,
          subtitle: bound.isEmpty ? null : '$names · ${l.worldBookEntries(bound.fold(0, (a, b) => a + b.entries.length))}',
          icon: Ic.book,
          value: '${bound.length}',
          divider: false,
          onTap: () => openWorldBooks(c),
        ),
      ],
    );
  }
}

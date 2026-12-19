import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/ui_kit.dart';
import '../data/recall/recall_models.dart';
import '../data/store.dart';
import '../data/recall/recall_distill_result.dart';
import '../l10n/x.dart';
import 'human_widgets.dart';
import 'tg_cells.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key, this.initialChatId});

  final String? initialChatId;

  @override
  State<MemoryPage> createState() => _MemoryState();
}

class _MemoryState extends State<MemoryPage> {
  late String? _chatId = widget.initialChatId;
  String _query = '';
  bool _distilling = false;

  Future<String?> _input(
          BuildContext context, String title, String initial, String hint,
          {int maxLines = 10}) =>
      showTgInput(context,
          title: title,
          initial: initial,
          hint: hint,
          maxLines: maxLines,
          confirmLabel: context.l.actionSave);

  RecallAtom _copy(RecallAtom atom,
          {bool? locked,
          bool? alwaysOn,
          String? text,
          List<String>? triggers}) =>
      RecallAtom(
        id: atom.id,
        scope: atom.scope,
        kind: atom.kind,
        text: text ?? atom.text,
        triggers: triggers ?? atom.triggers,
        locked: locked ?? atom.locked,
        alwaysOn: alwaysOn ?? atom.alwaysOn,
        version: atom.version + 1,
        createdAt: atom.createdAt,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );

  Future<void> _editAtom(
      BuildContext context, Store store, RecallAtom? atom, String scope) async {
    final l = context.l;
    final cardTitle =
        scope == globalRecallScope ? l.memoryGlobalProfile : l.memoryRoleHeader;
    final cardHint =
        scope == globalRecallScope ? l.memoryGlobalHint : l.memoryRoleHint;
    final text = await _input(context, cardTitle, atom?.text ?? '', cardHint);
    if (text == null || !context.mounted || text.trim().isEmpty) return;
    final triggers = await _input(context, l.memoryTriggersTitle,
        atom?.triggers.join('\n') ?? '', l.memoryTriggersHint,
        maxLines: 4);
    if (triggers == null || !context.mounted) return;
    final cleaned = triggers
        .split(RegExp(r'[\n,]'))
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .take(12)
        .toList();
    final now = DateTime.now().millisecondsSinceEpoch;
    await store.saveRecallAtom(atom == null
        ? RecallAtom(
            id: now.toString(),
            scope: scope,
            kind: RecallKind.fact,
            text: text.trim(),
            triggers: cleaned,
            createdAt: now,
            updatedAt: now)
        : _copy(atom, text: text.trim(), triggers: cleaned));
  }

  void _showAtomMenu(
      BuildContext c, Store store, RecallAtom atom, AppLocalizations l) {
    final center = MediaQuery.sizeOf(c).center(Offset.zero);
    showTgMenu(c,
        anchor: Rect.fromCenter(center: center, width: 1, height: 1),
        items: [
          MenuItem(atom.locked ? l.memoryUnlock : l.memoryLock, Ic.lock,
              () => store.saveRecallAtom(_copy(atom, locked: !atom.locked))),
          MenuItem(atom.alwaysOn ? l.memoryUnpin : l.memoryPin, Ic.pin,
              () => store.saveRecallAtom(_copy(atom, alwaysOn: !atom.alwaysOn))),
          MenuItem(l.actionDelete, Ic.trash, () => store.deleteRecallAtom(atom),
              danger: true),
        ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final store = Store.of(context);
    final recall = store.recallStore;
    return HPage(
      title: l.memoryTitle,
      body: (c, h, p) {
        final chats = store.sorted;
        final selected = chats.where((chat) => chat.id == _chatId).firstOrNull;
        final scope = selected?.id ?? globalRecallScope;
        final profile = recall?.profile(scope) ?? RecallProfile(scope);
        final canAdd = recall != null && recall.remaining(scope) > 0;
        final atoms = (recall?.atoms(scope) ?? const <RecallAtom>[])
            .where((atom) =>
                _query.isEmpty ||
                atom.text.toLowerCase().contains(_query.toLowerCase()) ||
                atom.triggers.any((word) =>
                    word.toLowerCase().contains(_query.toLowerCase())))
            .toList();
        final title = selected?.persona.name ?? l.memoryGlobalProfile;
        return [
          TgSection(children: [
            TgTextCell(
              title: l.memoryFilter,
              value: title,
              icon: Ic.list,
              onTap: () {
                final at = chats.indexWhere((chat) => chat.id == _chatId);
                setState(() => _chatId = chats.isEmpty
                    ? null
                    : at < 0
                        ? chats.first.id
                        : at + 1 >= chats.length
                            ? null
                            : chats[at + 1].id);
              },
            ),
            TgTextCell(
              title: _query.isEmpty ? l.chatsSearchHint : _query,
              subtitle: l.memoryTapToEdit,
              icon: Ic.search,
              divider: false,
              onTap: () async {
                final value = await _input(
                    c, l.chatsSearchHint, _query, l.chatsSearchHint);
                if (value != null && mounted) {
                  setState(() => _query = value.trim());
                }
              },
            ),
          ]),
          TgSection(
            header:
                selected == null ? l.memoryGlobalProfile : l.memoryRoleHeader,
            children: [
              TgTextCell(
                title: profile.core.isEmpty ? l.memoryEmptyDoc : profile.core,
                subtitle: l.memoryTapToEdit,
                divider: false,
                onTap: () async {
                  final text =
                      await _input(c, title, profile.core, l.memoryGlobalHint);
                  if (text != null && mounted) {
                    await store.saveRecallProfile(RecallProfile(scope,
                        core: text.trim(),
                        monologue: profile.monologue,
                        distilledThrough: profile.distilledThrough,
                        distilledAt: profile.distilledAt,
                        version: profile.version + 1));
                  }
                },
              ),
            ],
          ),
          if (selected != null)
            TgSection(
              header: l.memoryMonologueHeader,
              footer: l.memoryMonologueFooter,
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Text(
                    profile.monologue.isEmpty
                        ? l.memoryMonologueEmpty
                        : profile.monologue,
                    style: TextStyle(
                      color: profile.monologue.isEmpty ? p.subtitle : p.title,
                      fontSize: 15,
                      height: 1.4,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ],
            ),
          TgSection(
            header: l.recallManage,
            footer: l.memoryFooter,
            children: [
              for (final atom in atoms)
                TgTextCell(
                  title: atom.text,
                  subtitle: atom.triggers.join(l.listSep),
                  icon: atom.locked
                      ? Ic.lock
                      : atom.alwaysOn
                          ? Ic.pin
                          : Ic.list,
                  color: atom.locked ? p.subtitle : null,
                  trailing: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _showAtomMenu(c, store, atom, l),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: TgIcon(Ic.more, color: p.subtitle, size: 18),
                    ),
                  ),
                  onTap: () => _editAtom(c, store, atom, scope),
                  onLongPress: () => _showAtomMenu(c, store, atom, l),
                ),
              TgTextCell(
                title: l.actionAdd,
                icon: Ic.plus,
                color: p.accent,
                divider: false,
                value: canAdd ? null : l.recallCapacityReached,
                onTap: canAdd ? () => _editAtom(c, store, null, scope) : null,
              ),
            ],
          ),
          if (selected != null && store.recallSettings.enabled)
            TgSection(children: [
              TgTextCell(
                title: _distilling ? l.memoryDistilling : l.memoryDistillNow,
                icon: Ic.regen,
                color: p.accent,
                divider: false,
                onTap: _distilling
                    ? null
                    : () async {
                        setState(() => _distilling = true);
                        try {
                          final result = await store
                              .distillRecallResult(selected, manual: true);
                          if (!context.mounted) return;
                          final message = switch (result.status) {
                            RecallDistillStatus.updated => l.memoryDistillDone,
                            RecallDistillStatus.processed =>
                              l.memoryDistillProcessed(
                                  result.processedMessages),
                            RecallDistillStatus.nothingNew =>
                              l.memoryDistillNothing,
                            RecallDistillStatus.disabled =>
                              l.memoryDistillDisabled,
                            RecallDistillStatus.noModel =>
                              l.memoryDistillNoModel,
                            RecallDistillStatus.busy => l.memoryDistillBusy,
                            RecallDistillStatus.cancelled =>
                              l.memoryDistillCancelled,
                            RecallDistillStatus.conflict =>
                              l.memoryDistillConflict,
                            RecallDistillStatus.failed => result.error == null
                                ? l.memoryDistillFailed
                                : '${l.memoryDistillFailed}: ${result.error!.message}',
                          };
                          showBulletin(context, message);
                        } finally {
                          if (context.mounted) {
                            setState(() => _distilling = false);
                          }
                        }
                      },
              ),
            ]),
        ];
      },
    );
  }
}

import 'package:flutter/widgets.dart';

import '../core/anim.dart' show Tap;
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/models.dart' show Chat;
import '../data/recall/recall_models.dart';
import '../data/store.dart';
import '../data/recall/recall_distill_result.dart';
import '../l10n/x.dart';
import 'ai_widgets.dart';
import 'human_widgets.dart';
import 'tg_cells.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key, this.initialChatId});

  final String? initialChatId;

  @override
  State<MemoryPage> createState() => _MemoryState();
}

/// The editor takes up to 600 runes; triggers stay capped at 16 entries.
const _maxCardRunes = 600;
const _maxTriggers = 16;

/// Keeps the editor inside the card contract the store validates on commit
/// (RecallAtom.fromJson enforces the same 600-rune / 16-trigger caps).
String _clampRunes(String value, int maxRunes) {
  final runes = value.runes.toList();
  return runes.length <= maxRunes
      ? value
      : String.fromCharCodes(runes.take(maxRunes));
}

class _MemoryState extends State<MemoryPage> {
  late String? _chatId = widget.initialChatId;
  String _query = '';
  bool _distilling = false;

  /// null shows every card, '' only the ungrouped buffer, otherwise one topic.
  String? _topicFilter;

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
        topicId: atom.topicId,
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
        .take(_maxTriggers)
        .toList();
    final body = _clampRunes(text.trim(), _maxCardRunes);
    final now = DateTime.now().millisecondsSinceEpoch;
    await store.saveRecallAtom(atom == null
        ? RecallAtom(
            id: now.toString(),
            scope: scope,
            kind: RecallKind.fact,
            text: body,
            triggers: cleaned,
            createdAt: now,
            updatedAt: now)
        : _copy(atom, text: body, triggers: cleaned));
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

  /// Whole-warehouse curation for the current chat scope; global scope has no
  /// chat to curate, so the entry only renders when a chat is selected.
  Future<void> _curateTopics(BuildContext c, Store store, Chat chat) async {
    final l = c.l;
    final targets = await store.curateRecallTopics(chat);
    if (!c.mounted) return;
    showBulletin(
        c,
        targets.isEmpty
            ? l.memoryCurateNone
            : l.memoryCurateQueued(targets.length));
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
        final topics = recall?.topics(scope) ?? const <RecallTopic>[];
        final topicName = <String, String>{
          for (final topic in topics) topic.id: topic.name,
        };
        String filterLabel() => switch (_topicFilter) {
              null => l.memoryTopicAll,
              '' => l.memoryTopicUngrouped,
              final id => topicName[id] ?? l.memoryTopicAll,
            };
        bool matchesFilter(RecallAtom atom) => switch (_topicFilter) {
              null => true,
              '' => atom.topicId == null,
              final id => atom.topicId == id,
            };
        final atoms = (recall?.atoms(scope) ?? const <RecallAtom>[])
            .where(matchesFilter)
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
              title: l.memoryTopicFilter,
              value: filterLabel(),
              icon: Ic.folder,
              onTap: () async {
                // The all/ungrouped entries use sentinel keys that cannot
                // collide with a topic id (ids are never 'all'/'ungrouped').
                const allKey = r'\u0000all';
                const looseKey = r'\u0000loose';
                String keyOf(String? filter) => switch (filter) {
                      null => allKey,
                      '' => looseKey,
                      final id => id,
                    };
                final picked = await showAiSelect<String>(
                  c,
                  title: l.memoryTopicFilter,
                  value: keyOf(_topicFilter),
                  options: [
                    (value: allKey, label: l.memoryTopicAll, sub: null),
                    (value: looseKey, label: l.memoryTopicUngrouped, sub: null),
                    for (final topic in topics)
                      (value: topic.id, label: topic.name, sub: null),
                  ],
                );
                if (picked != null && c.mounted) {
                  setState(() => _topicFilter =
                      picked == allKey ? null : (picked == looseKey ? '' : picked));
                }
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
                _MemoryCard(
                  atom: atom,
                  topicName: atom.topicId == null
                      ? null
                      : topicName[atom.topicId!],
                  query: _query,
                  onMenu: () => _showAtomMenu(c, store, atom, l),
                  onEdit: () => _editAtom(c, store, atom, scope),
                ),
              TgTextCell(
                title: l.actionAdd,
                icon: Ic.plus,
                color: p.accent,
                value: canAdd ? null : l.recallCapacityReached,
                onTap: canAdd ? () => _editAtom(c, store, null, scope) : null,
              ),
              if (selected != null)
                TgTextCell(
                  title: l.memoryCurateTopics,
                  subtitle: l.memoryCurateHint,
                  icon: Ic.regen,
                  color: p.accent,
                  divider: false,
                  onTap: () => _curateTopics(c, store, selected),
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

/// One memory card: the full multi-line evolution timeline renders without
/// truncation, the trigger row and the topic tag sit under the body.
class _MemoryCard extends StatelessWidget {
  const _MemoryCard({
    required this.atom,
    required this.query,
    required this.onMenu,
    required this.onEdit,
    this.topicName,
  });

  final RecallAtom atom;
  final String query;
  final String? topicName;
  final VoidCallback onMenu;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    final highlighted = query.isNotEmpty &&
        (atom.text.toLowerCase().contains(query.toLowerCase()) ||
            atom.triggers
                .any((word) => word.toLowerCase().contains(query.toLowerCase())));
    return Tap(
      highlight: true,
      onTap: onEdit,
      onLongPress: onMenu,
      child: Stack(children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            const SizedBox(width: 21),
            TgIcon(
                atom.locked
                    ? Ic.lock
                    : atom.alwaysOn
                        ? Ic.pin
                        : Ic.list,
                color: p.icon,
                size: 24,
                stroke: 1.8),
            const SizedBox(width: 27),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The evolution timeline keeps every newline visible.
                  Text(atom.text,
                      style: TextStyle(
                          color: highlighted ? p.accent : p.title,
                          fontSize: 14.5,
                          height: 1.3,
                          fontWeight: FontWeight.w400,
                          decoration: TextDecoration.none)),
                  if (topicName != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(l.memoryTopicTag(topicName!),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.subtitle,
                              fontSize: 12,
                              height: 1.2,
                              decoration: TextDecoration.none)),
                    ),
                  if (atom.triggers.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(atom.triggers.join(l.listSep),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.subtitle,
                              fontSize: 12.5,
                              height: 1.2,
                              decoration: TextDecoration.none)),
                    ),
                ],
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onMenu,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: TgIcon(Ic.more, color: p.subtitle, size: 18),
              ),
            ),
            const SizedBox(width: 7),
          ]),
        ),
        Positioned(
          left: 72,
          right: 0,
          bottom: 0,
          child: Container(height: .5, color: p.divider),
        ),
      ]),
    );
  }
}

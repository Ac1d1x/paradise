import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/ui_kit.dart';
import '../data/models.dart';
import '../data/store.dart';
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
  bool _distilling = false;

  Future<void> _editText(
    BuildContext c, {
    required String title,
    required String initial,
    required String hint,
    required void Function(String value) save,
    int maxLines = 10,
  }) async {
    final l = c.l;
    final edited = await showTgInput(
      c,
      title: title,
      initial: initial,
      hint: hint,
      maxLines: maxLines,
      confirmLabel: l.actionSave,
    );
    if (edited == null || !mounted) return;
    save(edited);
  }

  Future<void> _distillNow(BuildContext c, Store store, Chat chat) async {
    if (_distilling) return;
    setState(() => _distilling = true);
    final res = await store.distillMemory(chat, force: true);
    if (!mounted) return;
    setState(() => _distilling = false);
    final l = context.l;
    if (!res.ok) {
      showBulletin(context, res.error ?? l.memoryDistillFailed);
    } else if (res.updated) {
      showBulletin(context, l.memoryDistillDone);
    } else {
      showBulletin(context, l.memoryDistillNothing);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final store = Store.of(context);
    return HPage(
      title: l.memoryTitle,
      body: (c, h, p) {
        final chats = store.sorted;
        final scopes = <String?>[null, ...chats.map((e) => e.id)];
        final current =
            _chatId != null && chats.any((e) => e.id == _chatId) ? _chatId : null;
        final at = scopes.indexOf(current);
        final selectedChat = current == null
            ? null
            : chats.where((e) => e.id == current).firstOrNull;
        String scopeLabel(String? id) {
          if (id == null) return l.memoryGlobalProfile;
          return chats.where((e) => e.id == id).firstOrNull?.persona.name ?? id;
        }

        final globalText = h.memory.globalProfile.trim();
        final roleText =
            selectedChat == null ? '' : h.memory.roleNoteOf(selectedChat.id).trim();
        final monologue = selectedChat == null
            ? ''
            : h.memory.monologueOf(selectedChat.id).trim();
        final pending = selectedChat == null
            ? 0
            : store.memoryDistiller.pendingMessages(selectedChat, h.memory).length;

        return [
          TgSection(children: [
            TgTextCell(
              title: l.memoryFilter,
              value: scopeLabel(current),
              icon: Ic.list,
              divider: false,
              onTap: () {
                setState(() => _chatId = scopes[(at + 1) % scopes.length]);
              },
            ),
          ]),
          if (selectedChat == null)
            TgSection(
              header: l.memoryGlobalProfile,
              footer: l.memoryGlobalFooter,
              children: [
                TgTextCell(
                  title: globalText.isEmpty ? l.memoryEmptyDoc : globalText,
                  subtitle: l.memoryTapToEdit,
                  divider: globalText.isNotEmpty,
                  onTap: () => _editText(
                    c,
                    title: l.memoryGlobalProfile,
                    initial: h.memory.globalProfile,
                    hint: l.memoryGlobalHint,
                    save: (v) {
                      h.memory.setGlobalProfile(v);
                      h.changed(memory: true);
                    },
                  ),
                ),
                TgExpandable(
                  expanded: globalText.isNotEmpty,
                  child: TgTextCell(
                    title: l.actionClear,
                    icon: Ic.trash,
                    color: p.danger,
                    divider: false,
                    onTap: () {
                      h.memory.setGlobalProfile('');
                      h.changed(memory: true);
                    },
                  ),
                ),
              ],
            )
          else ...[
            TgSection(
              header: l.memoryMonologueHeader,
              footer: l.memoryMonologueFooter,
              children: [
                TgTextCell(
                  title: monologue.isEmpty ? l.memoryMonologueEmpty : monologue,
                  subtitle: l.memoryTapToEdit,
                  divider: false,
                  onTap: () => _editText(
                    c,
                    title: l.memoryMonologueHeader,
                    initial: h.memory.monologueOf(selectedChat.id),
                    hint: l.memoryMonologueHint,
                    maxLines: 4,
                    save: (v) {
                      h.memory.setMonologue(selectedChat.id, v);
                      h.changed(memory: true);
                    },
                  ),
                ),
              ],
            ),
            TgSection(
              header: l.memoryRoleHeader,
              footer: l.memoryFooter,
              children: [
                TgTextCell(
                  title: roleText.isEmpty ? l.memoryEmptyDoc : roleText,
                  subtitle: l.memoryTapToEdit,
                  divider: true,
                  onTap: () => _editText(
                    c,
                    title: '${selectedChat.persona.name} · ${l.memoryRoleHeader}',
                    initial: h.memory.roleNoteOf(selectedChat.id),
                    hint: l.memoryRoleHint,
                    save: (v) {
                      h.memory.setRoleNote(selectedChat.id, v);
                      h.changed(memory: true);
                    },
                  ),
                ),
                TgTextCell(
                  title: _distilling ? l.memoryDistilling : l.memoryDistillNow,
                  subtitle: l.memoryPendingCount(pending),
                  icon: Ic.regen,
                  color: p.accent,
                  divider: roleText.isNotEmpty || monologue.isNotEmpty,
                  onTap: _distilling
                      ? null
                      : () => _distillNow(c, store, selectedChat),
                ),
                TgExpandable(
                  expanded: roleText.isNotEmpty || monologue.isNotEmpty,
                  child: TgTextCell(
                    title: l.memoryClearChat,
                    icon: Ic.trash,
                    color: p.danger,
                    divider: false,
                    onTap: () {
                      h.memory.clearChat(selectedChat.id);
                      h.changed(memory: true);
                    },
                  ),
                ),
              ],
            ),
          ],
        ];
      },
    );
  }
}


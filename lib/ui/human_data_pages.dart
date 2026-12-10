import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/human/hub.dart';
import '../data/human/human_models.dart';
import '../data/human/mcp_client.dart';
import '../data/human/memory.dart';
import '../data/human/sticker_lib.dart';
import '../data/store.dart';
import '../l10n/x.dart';
import 'human_widgets.dart';
import 'media_bubbles.dart' show walletFill, walletInk;
import 'shop_page.dart';
import 'sticker_widgets.dart';
import 'tg_cells.dart';
import 'tool_descriptions.dart';

export 'human_widgets.dart'
    show kBuiltinTools, kCompanionTools, kCoreTools, kWorkspaceTools;

// ---------------------------------------------------------------- stickers

Future<void> editStickerFlow(BuildContext c, UserSticker s) async {
  final l = c.l;
  final h = Store.read(c).human!;
  final name = TextEditingController(text: s.name);
  final emo = TextEditingController(text: s.emotion);
  final tags = TextEditingController(text: s.tags.join(', '));
  final cat = TextEditingController(text: s.category);
  final r = await showTgDialog<String>(
    c,
    title: s.label,
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      stickerView(s, 72),
      const SizedBox(height: 8),
      TgField(controller: name, hint: l.stickerFieldName),
      const SizedBox(height: 6),
      TgField(controller: emo, hint: l.stickerFieldEmotion),
      const SizedBox(height: 6),
      TgField(controller: tags, hint: l.stickerFieldTags),
      const SizedBox(height: 6),
      TgField(controller: cat, hint: l.stickerFieldCategory),
    ]),
    actions: [
      DialogAction(l.actionDelete, 'del', danger: true),
      DialogAction(s.favorite ? l.stickerUnfavorite : l.stickerFavorite, 'fav'),
      DialogAction(l.actionSave, 'save')
    ],
  );
  if (r == 'del') {
    h.stickers.remove(s.id);
  } else if (r == 'fav') {
    s.favorite = !s.favorite;
  } else if (r == 'save') {
    s.name = name.text.trim();
    s.emotion = emo.text.trim();
    s.tags = tags.text
        .split(RegExp(r'[,，、]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    s.category = cat.text.trim().isEmpty ? 'General' : cat.text.trim();
  }
  for (final x in [name, emo, tags, cat]) {
    x.dispose();
  }
  if (r != null) h.changed();
}

class StickerSettingsPage extends StatefulWidget {
  const StickerSettingsPage({super.key});
  @override
  State<StickerSettingsPage> createState() => _StickerSettingsState();
}

class _StickerSettingsState extends State<StickerSettingsPage> {
  final _q = TextEditingController();
  String? _cat;
  var _favs = false;
  var _recent = false;

  /// ids picked for a batch action, empty means the grid is in browse mode
  final Set<String> _sel = {};

  @override
  void initState() {
    super.initState();
    _q.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  bool get _picking => _sel.isNotEmpty;

  /// Tapping a cell in batch mode adds or removes it, otherwise it opens the
  /// editor. A long press starts the batch mode on the pressed sticker.
  void _tapCell(UserSticker s) {
    if (_picking) {
      setState(() => _sel.contains(s.id) ? _sel.remove(s.id) : _sel.add(s.id));
      return;
    }
    editStickerFlow(context, s);
  }

  void _holdCell(UserSticker s) {
    if (_picking) return;
    setState(() => _sel.add(s.id));
    HapticFeedback.mediumImpact();
  }

  Future<void> _batch() async {
    if (_sel.isEmpty) return;
    final l = context.l;
    final lib = Store.read(context).human!.stickers;
    final ids = [..._sel];
    final all = ids.map((id) => lib.byId(id)).whereType<UserSticker>().toList();
    if (all.isEmpty) {
      setState(_sel.clear);
      return;
    }
    final what = await showTgDialog<String>(
      context,
      title: l.stickerCountSelected(all.length),
      actions: [
        DialogAction(l.actionCancel, null),
        DialogAction(l.stickerFavorite, 'fav'),
        DialogAction(l.stickerUnfavorite, 'unfav'),
        DialogAction(l.stickerBatchMove, 'move'),
        DialogAction(l.actionDelete, 'del', danger: true),
      ],
    );
    if (what == null || !mounted) return;
    if (what == 'del') {
      final ok = await showTgDialog<bool>(context,
          title: l.stickerBatchDeleteTitle(all.length),
          message: l.stickerBatchUndo,
          actions: [
            DialogAction(l.actionCancel, false),
            DialogAction(l.actionDelete, true, danger: true)
          ]);
      if (ok != true) return;
      lib.removeAll(ids);
    } else if (what == 'fav') {
      lib.setFavorite(ids, true);
    } else if (what == 'unfav') {
      lib.setFavorite(ids, false);
    } else if (what == 'move') {
      final name = await showTgInput(context,
          title: l.stickerFieldCategory,
          initial: '',
          hint: l.stickerBatchNow(all.first.category));
      if (name == null) return;
      lib.moveTo(ids, name);
    }
    if (!mounted) return;
    setState(_sel.clear);
    Store.read(context).human!.changed();
  }

  /// Picks everything the current filter shows, so a whole category can be
  /// cleared or moved in one go.
  void _selectVisible(List<UserSticker> list) {
    setState(() {
      for (final s in list) {
        _sel.add(s.id);
      }
    });
  }

  /// the same pill the panel's category strip uses, so the two sticker surfaces
  /// read as one design
  Widget _chip(Pal p, String label, bool on, VoidCallback tap) => Tap(
        scale: .94,
        onTap: tap,
        child: Container(
          margin: const EdgeInsets.only(right: 8, bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: on ? p.accent : p.gray,
              borderRadius: BorderRadius.circular(12)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (on) ...[TgIcon(Ic.check, color: p.dark ? const Color(0xFF0F1A24) : const Color(0xFFFFFFFF), size: 13, stroke: 2.4), const SizedBox(width: 5)],
            Text(label,
                style: hStyle(p,
                    size: 14,
                    color: on ? (p.dark ? const Color(0xFF0F1A24) : const Color(0xFFFFFFFF)) : p.title,
                    weight: FontWeight.w500)),
          ]),
        ),
      );

  /// [_chip] with a leading glyph, for the filters whose meaning is an icon
  /// rather than a word
  Widget _chipIcon(Pal p, Ic ic, String label, bool on, VoidCallback tap) => Tap(
        scale: .94,
        onTap: tap,
        child: Container(
          margin: const EdgeInsets.only(right: 8, bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: on ? p.accent : p.gray,
              borderRadius: BorderRadius.circular(12)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            TgIcon(ic,
                color: on ? (p.dark ? const Color(0xFF0F1A24) : const Color(0xFFFFFFFF)) : p.accent,
                size: 14,
                stroke: 2),
            const SizedBox(width: 5),
            Text(label,
                style: hStyle(p,
                    size: 14,
                    color: on ? (p.dark ? const Color(0xFF0F1A24) : const Color(0xFFFFFFFF)) : p.title,
                    weight: FontWeight.w500)),
          ]),
        ),
      );

  Widget _cell(Pal p, UserSticker s, double size) {
    final on = _sel.contains(s.id);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _tapCell(s),
      onLongPress: () => _holdCell(s),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: TgCurves.easeOut,
        width: size,
        height: size,
        decoration: BoxDecoration(
            color: on ? p.accent.withAlpha(30) : p.gray,
            borderRadius: BorderRadius.circular(14),
            border: on ? Border.all(color: p.accent, width: 1.5) : null),
        child: Stack(children: [
          Center(child: stickerView(s, size - 18)),
          if (s.favorite)
            Positioned(top: 5, right: 6, child: TgIcon(Ic.star, color: p.accent, size: 14, stroke: 2)),
          if (s.source == 'ai')
            Positioned(
                bottom: 4,
                left: 6,
                child: Text(L10n.current.stickerAiBadge,
                    style: hStyle(p, size: 10, color: p.accent, weight: FontWeight.w600))),
          if (s.emotion.isNotEmpty)
            Positioned(
                bottom: 4,
                right: 6,
                child: Text(s.emotion,
                    style: hStyle(p, size: 10, color: p.subtitle))),
          if (_picking)
            Positioned(
              top: 4,
              left: 5,
              child: on
                  ? TgIcon(Ic.check2, color: p.accent, size: 19, stroke: 2)
                  : Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: p.hint, width: 1.5)),
                    ),
            ),
        ]),
      ),
    );
  }

  /// the batch bar rides on top of the grid so a long library can still be
  /// scrolled while something is picked
  Widget _batchBar(Pal p) {
    final l = context.l;
    return Container(
      decoration: BoxDecoration(
          color: p.bar,
          border: Border(top: BorderSide(color: p.divider, width: .5))),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Row(children: [
        Expanded(
            child: Text(l.stickerCountSelected(_sel.length),
                style: hStyle(p, size: 15, weight: FontWeight.w600))),
        Tap(
            scale: .94,
            onTap: () => setState(_sel.clear),
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(l.actionCancel,
                    style: hStyle(p, size: 15, color: p.subtitle)))),
        Tap(
          scale: .94,
          onTap: _batch,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
                color: p.accent, borderRadius: BorderRadius.circular(20)),
            child: Text(l.stickerBatchActions,
                style: hStyle(p,
                    size: 15,
                    color: p.dark ? const Color(0xFF0F1A24) : const Color(0xFFFFFFFF),
                    weight: FontWeight.w600)),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return TgSettingsPage(
      title: l.stickerSettingsTitle,
      actions: [
        if (_picking)
          Tap(
              scale: .88,
              onTap: () => setState(_sel.clear),
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: TgIcon(Ic.check2, color: context.p.accent, size: 22)))
        else
          Tap(
              scale: .88,
              onTap: () => addStickerFlow(context),
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: TgIcon(Ic.plus, color: context.p.title, size: 24))),
      ],
      builder: (c, _) => HLive(builder: (c, h, p) {
        final lib = h.stickers;
        var list = _recent
            ? lib.recent(limit: 60)
            : lib.search(_q.text, category: _cat, favorites: _favs);
        if (_recent && _q.text.isNotEmpty)
          list = list.where((s) => s.matches(_q.text)).toList();
        const cell = 78.0;
        return Stack(children: [
          ListView(
            physics: const ClampingScrollPhysics(),
            padding: EdgeInsets.only(bottom: _picking ? 76 : 40),
            children: [
              Container(
                color: p.bg,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TgField(controller: _q, hint: l.stickerSearchHint),
                      const SizedBox(height: 10),
                      Wrap(children: [
                        _chip(
                            p,
                            l.searchFilterAll,
                            _cat == null && !_favs && !_recent,
                            () => setState(() {
                                  _cat = null;
                                  _favs = false;
                                  _recent = false;
                                })),
                        _chipIcon(p, Ic.star, l.stickerFavorites, _favs, () => setState(() {
                              _favs = !_favs;
                              _recent = false;
                            })),
                        _chip(
                            p,
                            l.stickerRecent,
                            _recent,
                            () => setState(() {
                                  _recent = !_recent;
                                  _favs = false;
                                })),
                        for (final cat in lib.categories)
                          _chip(
                              p,
                              cat,
                              _cat == cat,
                              () => setState(
                                  () => _cat = _cat == cat ? null : cat)),
                        if (list.isNotEmpty)
                          _chip(p, l.stickerSelectAll, false,
                              () => _selectVisible(list)),
                      ]),
                    ]),
              ),
              Container(
                color: p.bg,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                child: list.isEmpty
                    ? _emptyLibrary(p)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // the count rides under the filters, the way the panel
                          // names its set
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 8),
                            child: Text('${l.stickerMyStickers} · ${list.length}',
                                style: hStyle(p, size: 12, color: p.subtitle)),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [for (final s in list) _cell(p, s, cell)],
                          ),
                        ],
                      ),
              ),
              TgInfoCell(l.stickerLibraryFooter),
            ],
          ),
          if (_picking)
            Positioned(left: 0, right: 0, bottom: 0, child: _batchBar(p)),
        ]);
      }),
    );
  }

  /// an empty library used to be one line of grey copy, which left a whole page
  /// with nothing to look at and no obvious way out of it
  Widget _emptyLibrary(Pal p) {
    final l = context.l;
    final ink = p.dark ? const Color(0xFF0F1A24) : const Color(0xFFFFFFFF);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
      child: Column(children: [
        Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(color: p.gray, borderRadius: BorderRadius.circular(20)),
            child: Center(child: TgIcon(Ic.sticker, color: p.subtitle, size: 30, stroke: 1.6))),
        const SizedBox(height: 14),
        Text(l.stickerEmptyLibrary,
            textAlign: TextAlign.center,
            style: hStyle(p, size: 14, color: p.subtitle)),
        const SizedBox(height: 18),
        Tap(
          scale: .96,
          onTap: () => addStickerFlow(context),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
            decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(20)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              TgIcon(Ic.plus, color: ink, size: 16, stroke: 2.2),
              const SizedBox(width: 6),
              Text(l.actionAdd, style: hStyle(p, size: 15, color: ink, weight: FontWeight.w600)),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ memory

class MemoryPage extends StatelessWidget {
  const MemoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HPage(
      title: l.memoryTitle,
      actions: [
        Tap(
          scale: .88,
          onTap: () async {
            final h = Store.read(context).human!;
            final text = await showTgInput(context,
                title: l.memoryNew, initial: '', hint: l.memoryNewWhat, maxLines: 3);
            if (text == null || text.trim().isEmpty || !context.mounted) return;
            final t = await showTgDialog<String>(context,
                title: l.memoryNewType,
                actions: [
                  DialogAction(l.actionCancel, null),
                  for (final k in MemType.values) DialogAction(k.name, k.name),
                ]);
            if (t == null) return;
            h.memory.write(memTypeOf(t), text, weight: 2);
            h.changed();
          },
          child: Padding(
              padding: const EdgeInsets.all(12),
              child: TgIcon(Ic.plus, color: context.p.title, size: 24)),
        ),
      ],
      body: (c, h, p) {
        final items = [...h.memory.items]
          ..sort((a, b) => b.weight.compareTo(a.weight));
        final now = DateTime.now().millisecondsSinceEpoch;
        return [
          TgSection(footer: l.memoryFooter, children: [
            if (items.isEmpty) TgTextCell(title: l.memoryEmpty, divider: false),
            for (final m in items)
              TgTextCell(
                title: m.content,
                subtitle:
                    '${m.type.name} · w ${m.weight.toStringAsFixed(2)}${m.done ? ' · done' : ''}${m.forgotten ? ' · ${l.memoryForgotten}' : ''}${m.dueAt > 0 ? ' · ${l.memoryDue} ${DateTime.fromMillisecondsSinceEpoch(m.dueAt).toIso8601String().substring(0, 16)}' : ''}',
                subtitleColor: m.forgotten || m.done ? p.hint : null,
                onTap: () async {
                  final r = await showTgDialog<String>(c,
                      title: m.type.name,
                      message: m.content,
                      actions: [
                        DialogAction(l.actionDelete, 'del', danger: true),
                        if (m.sticky) DialogAction(l.memoryNotNeeded, 'done'),
                        if (m.forgotten)
                          DialogAction(l.memoryRestore, 'restore'),
                        DialogAction(l.memoryClose, null),
                      ]);
                  if (r == 'del') h.memory.remove(m.id);
                  if (r == 'done') h.memory.complete(m.id);
                  if (r == 'restore') {
                    m.forgotten = false;
                    m.weight = 1;
                    m.lastAccess = now;
                    m.decayedAt = now;
                  }
                  if (r != null) h.changed();
                },
              ),
          ]),
        ];
      },
    );
  }
}

// ------------------------------------------------------------------- tools

class ToolsPage extends StatefulWidget {
  const ToolsPage({super.key});
  @override
  State<ToolsPage> createState() => _ToolsState();
}

class _ToolsState extends State<ToolsPage> {
  var _busy = false;

  String _label(ToolPerm p) {
    final l = context.l;
    return switch (p) {
      ToolPerm.allow => l.toolPermAllow,
      ToolPerm.ask => l.toolPermAsk,
      ToolPerm.deny => l.toolPermDeny
    };
  }

  Future<void> _refresh(HumanHub hub) async {
    setState(() => _busy = true);
    await hub.mcp.refresh(hub.mcpServers);
    hub.changed();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _edit(BuildContext c, HumanHub hub, McpServerConfig? s) async {
    final l = c.l;
    final name = TextEditingController(text: s?.name ?? '');
    final url = TextEditingController(text: s?.url ?? '');
    final hdr = TextEditingController(
        text: s == null || s.headers.isEmpty ? '' : jsonEncode(s.headers));
    final r = await showTgDialog<String>(
      c,
      title: s == null ? l.toolAddServer : s.name,
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TgField(controller: name, hint: l.stickerFieldName),
        const SizedBox(height: 6),
        TgField(controller: url, hint: l.toolUrlHint),
        const SizedBox(height: 6),
        TgField(controller: hdr, hint: l.toolHeadersJson),
      ]),
      actions: [
        if (s != null) DialogAction(l.actionDelete, 'del', danger: true),
        DialogAction(l.actionCancel, null),
        DialogAction(l.actionSave, 'save')
      ],
    );
    final nameT = name.text.trim(),
        urlT = url.text.trim(),
        hdrT = hdr.text.trim();
    for (final x in [name, url, hdr]) {
      x.dispose();
    }
    if (r == null) return;
    final list = hub.settings.mcp;
    if (r == 'del' && s != null) {
      list.removeWhere((e) => e['id'] == s.id);
    } else if (r == 'save' && urlT.isNotEmpty) {
      Map<String, String> headers = {};
      try {
        if (hdrT.isNotEmpty)
          headers = {
            for (final e in (jsonDecode(hdrT) as Map).entries)
              '${e.key}': '${e.value}'
          };
      } catch (_) {}
      final cfg = McpServerConfig(
          id: s?.id ??
              's${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
          name: nameT.isEmpty ? Uri.tryParse(urlT)?.host ?? 'MCP' : nameT,
          url: urlT,
          headers: headers,
          enabled: s?.enabled ?? true);
      list.removeWhere((e) => e['id'] == cfg.id);
      list.add(cfg.toJson());
    }
    hub.changed();
    await _refresh(hub);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HPage(
      title: l.toolsTitle,
      actions: [
        Tap(
            scale: .88,
            onTap: () => _edit(context, Store.read(context).human!, null),
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: TgIcon(Ic.plus, color: context.p.title, size: 24)))
      ],
      body: (c, h, p) {
        final on = Store.read(c).workspace.toolsEnabled;
        // a tool with no description falls back to its own name rather than to an
        // empty subtitle, which rendered as a blank line under the row
        Widget permCell(String name, String? sub,
            {required bool external, bool last = false}) {
          final perm = h.permFor(name, external: external);
          return TgTextCell(
            title: name,
            subtitle: (sub == null || sub.isEmpty) ? name : sub,
            value: _label(perm),
            divider: !last,
            color: perm == ToolPerm.deny ? p.danger : null,
            onTap: () => h.setPerm(name, ToolPerm.values[(perm.index + 1) % 3]),
          );
        }

        return [
          TgSection(
              header: l.toolCoreHeader,
              footer: l.toolCoreFooter,
              children: [
                for (var i = 0; i < kCoreTools.length; i++)
                  permCell(kCoreTools[i], toolDescription(l, kCoreTools[i]),
                      external: false, last: i == kCoreTools.length - 1),
              ]),
          TgSection(
              header: l.toolCompanionHeader,
              footer: l.toolCompanionFooter,
              children: [
                for (var i = 0; i < kCompanionTools.length; i++)
                  permCell(
                      kCompanionTools[i], toolDescription(l, kCompanionTools[i]),
                      external: false, last: i == kCompanionTools.length - 1),
              ]),
          if (on)
            TgSection(
                header: l.toolWorkspaceHeader,
                footer: l.toolWorkspaceFooter,
                children: [
                  for (var i = 0; i < kWorkspaceTools.length; i++)
                    permCell(kWorkspaceTools.elementAt(i),
                        toolDescription(l, kWorkspaceTools.elementAt(i)),
                        external: false,
                        last: i == kWorkspaceTools.length - 1),
                ]),
          TgSection(
              header: l.toolServersHeader,
              footer: l.toolServersFooter,
              children: [
                for (final s in h.mcpServers)
                  TgTextCell(
                    title: s.name,
                    subtitle: h.mcp.errors[s.id] ??
                        mcpServerDescription(
                            s.url,
                            h.mcp.tools.where((t) => t.serverId == s.id).length,
                            l),
                    subtitleColor: h.mcp.errors[s.id] != null ? p.danger : null,
                    trailing: TgSwitch(
                        value: s.enabled,
                        onChanged: (v) {
                          final i =
                              h.settings.mcp.indexWhere((e) => e['id'] == s.id);
                          if (i >= 0) h.settings.mcp[i]['enabled'] = v;
                          h.changed();
                          _refresh(h);
                        }),
                    onTap: () => _edit(c, h, s),
                  ),
                TgTextCell(
                    title: _busy ? l.toolConnecting : l.toolRefresh,
                    icon: Ic.regen,
                    divider: false,
                    onTap: _busy ? null : () => _refresh(h)),
              ]),
          if (h.mcp.tools.isNotEmpty)
            TgSection(header: l.toolMcpHeader, footer: l.toolMcpFooter, children: [
              for (var i = 0; i < h.mcp.tools.length; i++)
                permCell(h.mcp.tools[i].key,
                    '${h.mcp.tools[i].serverName} · ${mcpToolDescription(h.mcp.tools[i].name, h.mcp.tools[i].description)}',
                    external: true, last: i == h.mcp.tools.length - 1),
            ]),
        ];
      },
    );
  }
}

// ------------------------------------------------------------------ wallet

class WalletPage extends StatelessWidget {
  const WalletPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HPage(
      title: l.humanWalletRow,
      body: (c, h, p) {
        final w = h.wallet;
        // the same fill and ink the wallet card uses inside a conversation, so
        // the two are one visual: telegram blue on the stock palettes, and the
        // wallpaper colour's bubble gradient once one is set
        final fill = walletFill(p, red: false, done: false);
        final ink = walletInk(p);
        return [
          Container(
            margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: LinearGradient(
                    colors: fill, begin: Alignment.topLeft, end: Alignment.bottomRight)),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.walletBalance, style: hStyle(p, size: 14, color: ink.clock)),
              const SizedBox(height: 6),
              Text('¥ ${w.balance.toStringAsFixed(2)}',
                  style: hStyle(p, size: 34, color: ink.ink, weight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(l.walletPretendNote, style: hStyle(p, size: 12.5, color: ink.soft)),
            ]),
          ),
          TgSection(children: [
            TgTextCell(
                icon: Ic.crown,
                title: l.shopEntry,
                subtitle: l.shopEntrySub,
                divider: false,
                onTap: () => Navigator.of(c)
                    .push(TgRoute(builder: (_) => const ShopPage()))),
          ]),
          TgSection(header: l.walletRecords, children: [
            if (w.txs.isEmpty) TgTextCell(title: l.walletEmpty, divider: false),
            for (final t in w.txs)
              TgTextCell(
                icon: t.kind == 'shop'
                    ? Ic.crown
                    : (t.kind == 'redpacket' ? Ic.hongbao : Ic.wallet),
                color: t.kind == 'redpacket'
                    ? const Color(0xFFE14A3E)
                    : (t.kind == 'shop' ? p.accent : null),
                title: t.title.isEmpty
                    ? (t.kind == 'redpacket'
                        ? l.walletRedPacket
                        : l.walletTransfer)
                    : t.title,
                subtitle:
                    '${DateTime.fromMillisecondsSinceEpoch(t.at).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} · ${t.status}',
                value:
                    '${t.amount >= 0 ? '+' : '−'}${t.amount.abs().toStringAsFixed(2)}',
              ),
          ]),
          TgSection(children: [
            TgTextCell(
                title: l.walletReset,
                color: p.danger,
                divider: false,
                onTap: () async {
                  final ok = await showTgDialog<bool>(c,
                      title: l.walletResetTitle,
                      actions: [
                        DialogAction(l.actionCancel, false),
                        DialogAction(l.walletResetAction, true, danger: true)
                      ]);
                  if (ok == true) {
                    w.txs.clear();
                    w.balance = 1000;
                    h.changed();
                  }
                }),
          ]),
        ];
      },
    );
  }
}

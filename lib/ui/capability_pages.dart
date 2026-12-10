import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/human/hub.dart';
import '../data/human/human_models.dart' show ToolPerm;
import '../data/human/mcp_client.dart';
import '../data/store.dart';
import '../l10n/x.dart';
import 'human_widgets.dart' show HPage, hOpen, kBaseTools;
import 'tg_cells.dart';
import 'tool_descriptions.dart';

void openBaseTools(BuildContext c) => hOpen(c, const BaseToolsPage());
void openMcpSettings(BuildContext c) => hOpen(c, const McpSettingsPage());

String baseToolsSummary(BuildContext c) {
  final st = Store.read(c);
  final l = c.l;
  return st.baseToolsEnabled ? l.baseToolsSubEnabled : l.baseToolsSubDisabled;
}

String mcpSettingsSummary(BuildContext c) {
  final st = Store.read(c);
  final l = c.l;
  final available = st.human?.mcp.tools.length ?? 0;
  return st.mcpEnabled
      ? '${l.mcpSubEnabled} · $available'
      : l.mcpSubDisabled;
}

String _permLabel(BuildContext c, ToolPerm p) {
  final l = c.l;
  return switch (p) {
    ToolPerm.allow => l.toolPermAllow,
    ToolPerm.ask => l.toolPermAsk,
    ToolPerm.deny => l.toolPermDeny,
  };
}

Widget _permCell(
  BuildContext c,
  HumanHub h,
  String name, {
  required bool external,
  bool last = false,
}) {
  final p = c.p;
  final perm = h.permFor(name, external: external);
  return TgTextCell(
    title: name,
    subtitle: toolDescription(c.l, name) ?? name,
    value: _permLabel(c, perm),
    divider: !last,
    color: perm == ToolPerm.deny ? p.danger : null,
    onTap: () => h.setPerm(name, ToolPerm.values[(perm.index + 1) % 3]),
  );
}

/// The base module's own panel: send_card, ask, and the two fallbacks.
class BaseToolsPage extends StatelessWidget {
  const BaseToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return HPage(
      title: l.baseToolsTitle,
      body: (c, h, p) {
        final st = Store.read(c);
        return [
          TgSection(
            footer: l.baseToolsFooter,
            children: [
              TgCheckCell(
                title: l.baseToolsTitle,
                subtitle: l.baseToolsEnabledSub,
                icon: Ic.list,
                value: st.baseToolsEnabled,
                divider: false,
                onChanged: st.setBaseToolsEnabled,
              ),
            ],
          ),
          if (st.baseToolsEnabled)
            TgSection(
              header: l.baseToolsHeader,
              footer: l.baseToolsPermissionFooter,
              children: [
                for (var i = 0; i < kBaseTools.length; i++)
                  _permCell(c, h, kBaseTools[i],
                      external: false, last: i == kBaseTools.length - 1),
              ],
            ),
        ];
      },
    );
  }
}

/// MCP as a peer module: one progressive tool, its servers and per-tool
/// permissions. The old shared tool page mixed this with base, companion and
/// workspace rows; this page owns only MCP.
class McpSettingsPage extends StatefulWidget {
  const McpSettingsPage({super.key});

  @override
  State<McpSettingsPage> createState() => _McpSettingsPageState();
}

class _McpSettingsPageState extends State<McpSettingsPage> {
  var _busy = false;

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
        DialogAction(l.actionSave, 'save'),
      ],
    );
    final nameT = name.text.trim();
    final urlT = url.text.trim();
    final hdrT = hdr.text.trim();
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
        if (hdrT.isNotEmpty) {
          headers = {
            for (final e in (jsonDecode(hdrT) as Map).entries)
              '${e.key}': '${e.value}'
          };
        }
      } catch (_) {}
      final cfg = McpServerConfig(
        id: s?.id ??
            's${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
        name: nameT.isEmpty ? Uri.tryParse(urlT)?.host ?? 'MCP' : nameT,
        url: urlT,
        headers: headers,
        enabled: s?.enabled ?? true,
      );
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
      title: l.mcpTitle,
      actions: [
        Tap(
          scale: .88,
          onTap: () => _edit(context, Store.read(context).human!, null),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: TgIcon(Ic.plus, color: context.p.title, size: 24),
          ),
        ),
      ],
      body: (c, h, p) {
        final st = Store.read(c);
        return [
          TgSection(
            footer: l.mcpFooter,
            children: [
              TgCheckCell(
                title: l.mcpEnabled,
                subtitle: l.mcpEnabledSub,
                icon: Ic.globe,
                value: st.mcpEnabled,
                divider: false,
                onChanged: st.setMcpEnabled,
              ),
            ],
          ),
          TgSection(
            header: l.toolServersHeader,
            footer: l.mcpProgressiveNote,
            children: [
              for (final s in h.mcpServers)
                TgTextCell(
                  title: s.name,
                  subtitle: h.mcp.errors[s.id] ??
                      mcpServerDescription(
                        s.url,
                        h.mcp.tools.where((t) => t.serverId == s.id).length,
                        l,
                      ),
                  subtitleColor: h.mcp.errors[s.id] != null ? p.danger : null,
                  trailing: TgSwitch(
                    value: s.enabled,
                    onChanged: (v) {
                      final i =
                          h.settings.mcp.indexWhere((e) => e['id'] == s.id);
                      if (i >= 0) h.settings.mcp[i]['enabled'] = v;
                      h.changed();
                      _refresh(h);
                    },
                  ),
                  onTap: () => _edit(c, h, s),
                ),
              TgTextCell(
                title: _busy ? l.toolConnecting : l.toolRefresh,
                icon: Ic.regen,
                divider: false,
                onTap: _busy ? null : () => _refresh(h),
              ),
            ],
          ),
          if (h.mcp.tools.isNotEmpty)
            TgSection(
              header: l.toolMcpHeader,
              footer: l.toolMcpFooter,
              children: [
                for (var i = 0; i < h.mcp.tools.length; i++)
                  _permCell(
                    c,
                    h,
                    h.mcp.tools[i].key,
                    external: true,
                    last: i == h.mcp.tools.length - 1,
                  ),
              ],
            ),
        ];
      },
    );
  }
}

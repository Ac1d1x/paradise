import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/conversation/reply_tool.dart' show ToolPerm;
import '../data/mcp/mcp_client.dart';
import '../data/store.dart';
import '../data/tool_center.dart';
import '../l10n/x.dart';
import 'human_widgets.dart' show hOpen, kBaseTools, kExtendedTools;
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
  final available = st.tools.mcp.tools.length;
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
  ToolCenter tools,
  String name, {
  String? subtitle,
  required bool external,
  bool last = false,
}) {
  final p = c.p;
  final perm = tools.permFor(name, external: external);
  return TgTextCell(
    title: name,
    subtitle: subtitle ?? toolDescription(c.l, name) ?? name,
    value: _permLabel(c, perm),
    divider: !last,
    color: perm == ToolPerm.deny ? p.danger : null,
    onTap: () => tools.setPerm(name, ToolPerm.values[(perm.index + 1) % 3]),
  );
}

/// Base tools & shared non-workspace tool permissions, backed by `ToolCenter`.
class BaseToolsPage extends StatelessWidget {
  const BaseToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return TgSettingsPage(
      title: l.baseToolsTitle,
      builder: (c, _) {
        final st = Store.of(c);
        return ListenableBuilder(
          listenable: st.tools,
          builder: (c, _) => ListView(
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 40),
            children: [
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
              TgExpandable(
                expanded: st.baseToolsEnabled,
                child: TgSection(
                  header: l.baseToolsHeader,
                  footer: l.baseToolsPermissionFooter,
                  children: [
                    for (var i = 0; i < kBaseTools.length; i++)
                      _permCell(
                        c,
                        st.tools,
                        kBaseTools[i],
                        external: false,
                        last: i == kBaseTools.length - 1,
                      ),
                  ],
                ),
              ),
              TgSection(
                header: l.extendedToolsHeader,
                footer: l.extendedToolsFooter,
                children: [
                  for (var i = 0; i < kExtendedTools.length; i++)
                    _permCell(
                      c,
                      st.tools,
                      kExtendedTools[i],
                      external: false,
                      last: i == kExtendedTools.length - 1,
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Independent MCP settings page backed by `ToolCenter`.
class McpSettingsPage extends StatefulWidget {
  const McpSettingsPage({super.key});

  @override
  State<McpSettingsPage> createState() => _McpSettingsPageState();
}

class _McpSettingsPageState extends State<McpSettingsPage> {
  var _busy = false;

  Future<void> _refresh(ToolCenter tools) async {
    setState(() => _busy = true);
    await tools.refreshMcp();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _edit(
      BuildContext c, ToolCenter tools, McpServerConfig? s) async {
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
    if (r == 'del' && s != null) {
      tools.removeServer(s.id);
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
      tools.upsertServer(cfg);
    }
    await _refresh(tools);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    return TgSettingsPage(
      title: l.mcpTitle,
      actions: [
        Tap(
          scale: .88,
          onTap: () => _edit(context, Store.read(context).tools, null),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: TgIcon(Ic.plus, color: context.p.title, size: 24),
          ),
        ),
      ],
      builder: (c, _) {
        final st = Store.of(c);
        final tools = st.tools;
        final p = c.p;
        return ListenableBuilder(
          listenable: tools,
          builder: (c, _) => ListView(
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 40),
            children: [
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
                  for (final s in tools.mcpServers)
                    TgTextCell(
                      title: s.name,
                      subtitle: tools.mcp.errors[s.id] ??
                          mcpServerDescription(
                            s.url,
                            tools.mcp.tools
                                .where((t) => t.serverId == s.id)
                                .length,
                            l,
                          ),
                      subtitleColor:
                          tools.mcp.errors[s.id] != null ? p.danger : null,
                      trailing: TgSwitch(
                        value: s.enabled,
                        onChanged: (v) {
                          tools.toggleServer(s.id, v);
                          _refresh(tools);
                        },
                      ),
                      onTap: () => _edit(c, tools, s),
                    ),
                  TgTextCell(
                    title: _busy ? l.toolConnecting : l.toolRefresh,
                    icon: Ic.regen,
                    divider: false,
                    onTap: _busy ? null : () => _refresh(tools),
                  ),
                ],
              ),
              TgExpandable(
                expanded: tools.mcp.tools.isNotEmpty,
                child: TgSection(
                  header: l.toolMcpHeader,
                  footer: l.toolMcpFooter,
                  children: [
                    for (var i = 0; i < tools.mcp.tools.length; i++)
                      _permCell(
                        c,
                        tools,
                        tools.mcp.tools[i].key,
                        subtitle:
                            '${tools.mcp.tools[i].serverName} · ${mcpToolDescription(tools.mcp.tools[i].name, tools.mcp.tools[i].description)}',
                        external: true,
                        last: i == tools.mcp.tools.length - 1,
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

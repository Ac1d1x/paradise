import 'dart:ui' show FontFeature;

import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/conversation/reply_tool.dart' show ToolPerm;
import '../data/store.dart';
import '../data/web/web_client.dart';
import '../data/web/web_config.dart';
import '../data/web/web_html.dart';
import '../l10n/x.dart';
import 'tg_cells.dart';
import 'tool_descriptions.dart';

void openWebSearchSettings(BuildContext context) =>
    Navigator.of(context).push(TgRoute(builder: (_) => const WebSearchPage()));

String webSearchSummary(Store st, AppLocalizations l) {
  final cfg = st.webConfig;
  if (!cfg.enabled) return l.profileOff;
  final name = cfg.engine == WebSearchEngine.exa ? 'Exa' : 'Bing';
  return '$name · ${l.webSearchKeylessTag}';
}

class WebSearchPage extends StatefulWidget {
  const WebSearchPage({super.key});

  @override
  State<WebSearchPage> createState() => _WebSearchPageState();
}

class _WebSearchPageState extends State<WebSearchPage> {
  bool _testing = false;
  int? _elapsedMs;
  String? _error;
  List<WebSearchHit> _hits = const [];
  WebSearchEngine? _testedEngine;

  Future<void> _runTest(WebConfig cfg) async {
    if (_testing) return;
    final engine = cfg.engine;
    setState(() {
      _testing = true;
      _error = null;
      _hits = const [];
      _elapsedMs = null;
      _testedEngine = engine;
    });
    final sw = Stopwatch()..start();
    try {
      final hits = await WebClient().search(
        'Flutter',
        engine: engine,
        maxResults: 3,
      );
      sw.stop();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _elapsedMs = sw.elapsedMilliseconds;
        _hits = hits;
      });
    } catch (e) {
      sw.stop();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _elapsedMs = sw.elapsedMilliseconds;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final st = Store.of(context);
    final cfg = st.webConfig;
    return TgSettingsPage(
      title: l.webSearchTitle,
      builder: (context, _) => ListenableBuilder(
        listenable: Listenable.merge([cfg, st.tools]),
        builder: (context, _) {
          final p = context.p;
          String permLabel(ToolPerm perm) => switch (perm) {
                ToolPerm.allow => l.toolPermAllow,
                ToolPerm.ask => l.toolPermAsk,
                ToolPerm.deny => l.toolPermDeny,
              };
          Widget permCell(String name, {required bool last}) {
            final perm = st.tools.permFor(name, external: false);
            return TgTextCell(
              title: name,
              subtitle: toolDescription(l, name) ?? name,
              value: permLabel(perm),
              divider: !last,
              color: perm == ToolPerm.deny ? p.danger : null,
              onTap: () =>
                  st.tools.setPerm(name, ToolPerm.values[(perm.index + 1) % 3]),
            );
          }

          return ListView(
            physics: const ClampingScrollPhysics(),
            padding: EdgeInsets.only(
              top: 12,
              bottom: MediaQuery.paddingOf(context).bottom + 32,
            ),
            children: [
              TgSection(
                footer: l.webSearchFooter,
                children: [
                  TgCheckCell(
                    title: l.webSearchEnabled,
                    subtitle: l.webSearchEnabledSub,
                    icon: Ic.search,
                    value: cfg.enabled,
                    divider: false,
                    onChanged: cfg.setEnabled,
                  ),
                ],
              ),
              TgExpandable.list(
                expanded: cfg.enabled,
                children: [
                  TgSection(
                    header: l.webSearchEngineHeader,
                    footer: cfg.engine == WebSearchEngine.exa
                        ? l.webSearchExaDesc
                        : l.webSearchBingDesc,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: TgSegmented(
                          labels: const ['Exa', 'Bing'],
                          index: cfg.engine == WebSearchEngine.exa ? 0 : 1,
                          onChanged: (i) => cfg.setEngine(
                            i == 0 ? WebSearchEngine.exa : WebSearchEngine.bing,
                          ),
                        ),
                      ),
                      TgCheckCell(
                        title: l.webSearchJsFallback,
                        subtitle: l.webSearchJsFallbackSub,
                        value: cfg.jsFallback,
                        divider: false,
                        onChanged: cfg.setJsFallback,
                      ),
                    ],
                  ),
                  TgSection(
                    header: l.webSearchToolsHeader,
                    children: [
                      permCell('web_search', last: false),
                      permCell('web_fetch', last: true),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: TgButton(
                      label: _testing ? l.webSearchTesting : l.webSearchTestBtn,
                      enabled: !_testing,
                      onTap: () => _runTest(cfg),
                    ),
                  ),
                  TgExpandable(
                    expanded: _error != null || _hits.isNotEmpty,
                    child: TgSection(
                      header: l.webSearchTestResultHeader,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                TgChip(
                                  _testedEngine == WebSearchEngine.bing
                                      ? 'Bing'
                                      : 'Exa',
                                  accent: _error == null,
                                ),
                                if (_elapsedMs != null) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    '${_elapsedMs} ms',
                                    style: TextStyle(
                                      color: p.subtitle,
                                      fontSize: 12.5,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ],
                              ]),
                              const SizedBox(height: 10),
                              if (_error != null)
                                Text(
                                  _error!,
                                  style: TextStyle(
                                    color: p.danger,
                                    fontSize: 13.5,
                                    height: 1.4,
                                    decoration: TextDecoration.none,
                                  ),
                                )
                              else
                                for (var i = 0; i < _hits.length; i++) ...[
                                  if (i > 0) const SizedBox(height: 10),
                                  Text(
                                    '${i + 1}. ${_hits[i].title}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: p.title,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      height: 1.3,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                  if (_hits[i].url.isNotEmpty)
                                    Text(
                                      _hits[i].url,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: p.subtitle,
                                        fontSize: 12,
                                        height: 1.35,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

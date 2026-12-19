import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/request_log.dart';
import '../../l10n/x.dart';
import '../tg_cells.dart';

void openAiDiagnostics(BuildContext context, RequestLog log) {
  Navigator.of(context)
      .push(TgRoute(builder: (_) => AiDiagnosticsPage(log: log)));
}

class AiDiagnosticsPage extends StatelessWidget {
  const AiDiagnosticsPage({super.key, required this.log});

  final RequestLog log;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final p = context.p;
    return TgSettingsPage(
      title: l.aiDiagTitle,
      builder: (context, _) => ListenableBuilder(
        listenable: log,
        builder: (context, _) {
          final entries = log.entries;
          return ListView(
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              const SizedBox(height: 12),
              TgSection(
                children: [
                  TgTextCell(
                    icon: Ic.copy,
                    title: l.aiDiagCopyAll,
                    onTap: entries.isEmpty
                        ? null
                        : () {
                            Clipboard.setData(ClipboardData(text: log.export()));
                            showBulletin(context, l.aiDiagCopied);
                          },
                  ),
                  TgTextCell(
                    icon: Ic.trash,
                    iconColor: p.danger,
                    title: l.aiDiagClear,
                    divider: false,
                    onTap: entries.isEmpty ? null : log.clear,
                  ),
                ],
              ),
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      l.aiDiagEmpty,
                      style: TextStyle(
                        color: p.subtitle,
                        fontSize: 14,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                )
              else
                TgSection(
                  header: '${entries.length}',
                  children: [
                    for (var i = 0; i < entries.length; i++)
                      _entryRow(context, entries[i], last: i == entries.length - 1),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _entryRow(
    BuildContext context,
    RequestLogEntry e, {
    required bool last,
  }) {
    final p = context.p;
    final l = context.l;
    final ok = e.outcome == 'ok';
    final status = e.status > 0 ? ' HTTP ${e.status}' : '';
    final tokens = (e.inputTokens > 0 || e.outputTokens > 0)
        ? '${l.listSep}${e.inputTokens}/${e.outputTokens}t'
            '${e.cacheReadTokens > 0 ? ' (cache ${e.cacheReadTokens})' : ''}'
        : '';
    final sub = [
      '${e.kind}${l.listSep}${e.protocol}${l.listSep}R${e.round}$status${l.listSep}${e.totalMs}ms$tokens',
      if (e.keyLabel.isNotEmpty) 'Key: ${e.keyLabel}',
      if (e.message.isNotEmpty) e.message,
    ].join('\n');
    return TgTextCell(
      title: '${e.providerName}${l.listSep}${e.model}',
      subtitle: sub,
      subtitleColor: ok ? null : p.danger,
      value: ok ? '${e.ttftMs}ms' : e.outcome,
      divider: !last,
    );
  }
}

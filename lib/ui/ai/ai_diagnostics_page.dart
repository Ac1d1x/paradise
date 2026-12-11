import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../data/ai/request_log.dart';
import '../../l10n/x.dart';
import '../tg_cells.dart';

void openAiDiagnostics(BuildContext context, RequestLog log) {
  Navigator.of(context).push(TgRoute(builder: (_) => AiDiagnosticsPage(log: log)));
}

class AiDiagnosticsPage extends StatelessWidget {
  const AiDiagnosticsPage({super.key, required this.log});

  final RequestLog log;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: log.export()));
    if (context.mounted) showBulletin(context, context.l.aiDiagCopied);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final p = context.p;
    return SwipeBack(
      child: ColoredBox(
        color: p.gray,
        child: ListenableBuilder(
          listenable: log,
          builder: (context, _) {
            final entries = log.entries;
            return Column(children: [
              TgActionBar(title: l.aiDiagTitle, raised: true),
              ColoredBox(
                color: p.bg,
                child: Row(children: [
                  Expanded(
                      child: TgTextCell(
                          title: l.aiDiagCopyAll,
                          icon: Ic.copy,
                          color: entries.isEmpty ? p.subtitle : p.accent,
                          divider: false,
                          onTap: entries.isEmpty ? null : () => _copy(context))),
                  Expanded(
                      child: TgTextCell(
                          title: l.actionClear,
                          icon: Ic.trash,
                          color: entries.isEmpty ? p.subtitle : p.danger,
                          divider: false,
                          onTap: entries.isEmpty ? null : log.clear)),
                ]),
              ),
              TgInfoCell(l.aiDiagMemoryOnly(RequestLog.cap)),
              Expanded(
                child: entries.isEmpty
                    ? Center(child: TgInfoCell(l.aiDiagEmpty, center: true))
                    : ListView.separated(
                        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
                        physics: const ClampingScrollPhysics(),
                        itemCount: entries.length,
                        itemBuilder: (_, index) => _EntryCell(entry: entries[index]),
                        separatorBuilder: (_, index) => SizedBox(height: .5, child: ColoredBox(color: p.divider)),
                      ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _EntryCell extends StatelessWidget {
  const _EntryCell({required this.entry});

  final RequestLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final p = context.p;
    final at = entry.at.toLocal();
    final kind = switch (entry.kind) {
      'chat' => l.aiDiagKindChat,
      'compact' => l.aiDiagKindCompact,
      'probe' => l.aiDiagKindProbe,
      'image' => l.aiDiagKindImage,
      'speech' => l.aiDiagKindSpeech,
      _ => entry.kind,
    };
    final outcome = switch (entry.outcome) {
      'ok' => l.aiDiagOutcomeOk,
      'error' => l.aiDiagOutcomeError,
      'stopped' => l.aiDiagOutcomeStopped,
      _ => entry.outcome,
    };
    final endpoint = [
      if (entry.providerName.isNotEmpty) entry.providerName,
      if (entry.model.isNotEmpty) entry.model,
    ].join(' · ');
    final text = TextStyle(
        color: p.subtitle, fontSize: 13, height: 1.35, decoration: TextDecoration.none, fontWeight: FontWeight.w400);
    return Container(
      color: p.bg,
      padding: const EdgeInsets.fromLTRB(21, 12, 21, 13),
      child: DefaultTextStyle(
        style: text,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 3, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('${L10n.date('yMMMd').format(at)} ${L10n.date('Hms').format(at)}'),
            Text(kind),
            TgChip(outcome, accent: entry.outcome == 'ok'),
          ]),
          if (endpoint.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(endpoint, style: text.copyWith(color: p.title, fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 10, runSpacing: 3, children: [
              Text(l.aiDiagKey(entry.keyLabel.isEmpty ? l.actionNone : entry.keyLabel)),
              if (entry.protocol.isNotEmpty) Text(entry.protocol),
              Text(l.aiHealthTtft(entry.ttftMs)),
              Text(l.aiDiagTotal(entry.totalMs)),
              Text(l.aiDiagAttempts(entry.attempts)),
              if (entry.inputTokens > 0 ||
                  entry.outputTokens > 0 ||
                  entry.cacheReadTokens > 0 ||
                  entry.cacheWriteTokens > 0)
                Text([
                  if (entry.inputTokens > 0) 'in ${entry.inputTokens}',
                  if (entry.cacheReadTokens > 0)
                    'hit ${entry.cacheReadTokens}',
                  if (entry.cacheWriteTokens > 0)
                    'write ${entry.cacheWriteTokens}',
                  if (entry.outputTokens > 0) 'out ${entry.outputTokens}',
                ].join(' · ')),
            ]),
          ),
          if (entry.errorKind != null || entry.status != 0 || entry.message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text([
                if (entry.errorKind case final error?) l.aiDiagErrorType(error.name),
                if (entry.status != 0) l.aiDiagHttpStatus(entry.status),
                if (entry.message.isNotEmpty) entry.message,
              ].join(' · ')),
            ),
        ]),
      ),
    );
  }
}

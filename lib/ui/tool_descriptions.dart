import 'package:paradise/l10n/x.dart';

/// User-facing description for every built-in tool.
String? toolDescription(AppLocalizations l, String tool) {
  return switch (tool) {
    'send_card' => l.toolDescSendCard,
    'ask' => l.toolDescAsk,
    'web_search' => l.toolDescWebSearch,
    'web_fetch' => l.toolDescWebFetch,
    'read_skill' => l.toolDescReadSkill,
    'generate_image' => l.toolDescGenerateImage,
    'speak' => l.toolDescSpeak,
    'remind' => l.toolDescRemind,
    'exec_command' => l.wsToolDescExec,
    'write_stdin' => l.wsToolDescStdin,
    'apply_patch' => l.wsToolDescPatch,
    'view_image' => l.wsToolDescViewImage,
    _ => null,
  };
}

String mcpToolDescription(String name, String description) {
  final d = description.trim().replaceAll('\n', ' ');
  return d.isEmpty ? name : d;
}

String mcpServerDescription(String url, int toolCount, AppLocalizations l) =>
    '${url.isEmpty ? l.toolNoUrl : url}\n${l.toolCountSuffix(toolCount)}';

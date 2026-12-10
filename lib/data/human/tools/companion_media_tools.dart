import '../../conversation/card_tool.dart';
import '../../conversation/reply_tool.dart';
import '../../models.dart';
import 'companion_tool_context.dart';

/// The companion's entire rich-content surface, expressed as one shared
/// `send_card` tool.
///
/// The wallet only appears when the pretend wallet is on, and reading a
/// workspace path only when the caller supplied the sandbox reader. The old
/// per-format tools (image/video url, html, svg, latex, file, transfer) have
/// all been folded into this adapter so the two reply modes cannot drift.
List<HTool> companionMediaTools(CompanionToolContext ctx) {
  return [
    sendCardTool(
      send: (text, {kind = MsgKind.text, data}) =>
          ctx.sendNow(text, kind: kind, data: data),
      readBytes: ctx.readWorkspaceBytes,
      transfer: ctx.settings.transferCards
          ? ({required amount, required note, required kind}) async {
              // No balance is kept. The stable id only lets a tap update the
              // one card in this chat, exactly like a real message.
              final id =
                  'tx_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
              return (id: id, amount: double.parse(amount.toStringAsFixed(2)));
            }
          : null,
    ),
  ];
}

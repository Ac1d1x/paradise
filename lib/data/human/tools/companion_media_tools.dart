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
  final chat = ctx.chat;
  final hub = ctx.hub;
  return [
    sendCardTool(
      send: (text, {kind = MsgKind.text, data}) =>
          ctx.sendNow(text, kind: kind, data: data),
      readBytes: ctx.readWorkspaceBytes,
      transfer: ctx.settings.wallet
          ? ({required amount, required note, required kind}) async {
              final tx = hub.wallet.offer(
                chatId: chat.id,
                amount: amount,
                title: note,
                kind: kind,
              );
              hub.changed();
              return (id: tx.id, amount: tx.amount);
            }
          : null,
    ),
  ];
}

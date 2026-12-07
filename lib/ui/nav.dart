import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../data/models.dart';
import '../l10n/x.dart';

final GlobalKey<NavigatorState> appNav = GlobalKey<NavigatorState>();

Future<bool> askToolPermission(String tool, Map<String, dynamic> args) async {
  final context = appNav.currentState?.overlay?.context;
  if (context == null) return false;
  final l = context.l;
  final text = const JsonEncoder.withIndent('  ').convert(args);
  final allowed = await showTgDialog<bool>(
    context,
    title: l.toolPermTitle,
    message:
        '$tool\n${text.length > 600 ? '${text.substring(0, 600)}…' : text}',
    actions: [
      DialogAction(l.toolPermDeny, false, danger: true),
      DialogAction(l.toolPermAllow, true),
    ],
  );
  return allowed == true;
}

const chatRouteName = '/chat';

class ChatRouteArgs {
  const ChatRouteArgs(this.chat,
      {this.jumpTo, this.query = '', this.search = false});

  final Chat chat;
  final String? jumpTo;
  final String query;
  final bool search;
}

void openChat(BuildContext context, Chat chat,
    {String? jumpTo, String query = '', bool search = false}) {
  Navigator.of(context).pushNamed<void>(
    chatRouteName,
    arguments:
        ChatRouteArgs(chat, jumpTo: jumpTo, query: query, search: search),
  );
}

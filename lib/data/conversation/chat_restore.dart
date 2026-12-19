import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../db.dart';
import '../models.dart';

Future<void> restoreChatBatch({
  required ChatDb? db,
  required SharedPreferences prefs,
  required List<Chat> current,
  required List<Chat> chats,
  required Map<String, dynamic>? data,
  required Map<String, int> ordersById,
  required int maxOrd,
  required void Function(Chat) install,
}) async {
  var ord = maxOrd;
  final orders = {for (final c in chats) c: ordersById[c.id] ?? ++ord};

  if (db != null) {
    await db.restoreChats(orders, data);
  } else {
    final merged = {
      for (final c in [...current, ...chats]) c.id: c.toJson()
    };
    if (!await prefs.setString('chats', jsonEncode(merged.values.toList()))) {
      await prefs.reload();
      throw StateError('Chat restore failed');
    }
  }
  for (final c in chats) {
    ordersById[c.id] = orders[c]!;
    install(c);
  }
}

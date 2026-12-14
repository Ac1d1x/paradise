import 'dart:typed_data';

import '../human_models.dart';
import '../hub.dart';
import '../engine/human_run_state.dart';
import '../../conversation/reply_run.dart';
import '../../models.dart';
import '../../world_book/world_store.dart';

/// Per generation scratch shared between the engine and the tools.
typedef ToolEnv = HumanRunState;

typedef CompanionToolSend = Future<Msg?> Function(String text,
    {MsgKind kind, Map<String, dynamic>? data});

/// The scratch and callbacks one humanized tool table needs.
///
/// Tool families receive this object instead of the whole conversation engine,
/// so each file can be tested and changed without the reply loop in view.
class CompanionToolContext {
  CompanionToolContext({
    required this.chat,
    required this.env,
    required this.hub,
    required this.worldBooks,
    required this.canSeeImages,
    required this.waitForPoll,
    required this.findMsg,
    required this.recallMessage,
    required this.timeBlock,
    required this.sendNow,
    required this.readWorkspaceBytes,
    required this.sleep,
  });

  final Chat chat;
  final ToolEnv env;
  final HumanHub hub;
  final WorldStore worldBooks;
  final bool Function(Chat chat) canSeeImages;
  final Future<String> Function(Chat, Msg, ConversationRun) waitForPoll;
  final Msg? Function(Chat, String) findMsg;
  final String Function(Chat, String) recallMessage;
  final String Function(Chat, int) timeBlock;
  final CompanionToolSend sendNow;
  final Future<Uint8List> Function(String path) readWorkspaceBytes;
  final Future<void> Function(int ms) sleep;

  HumanSettings get settings => hub.settings;
  HumanState get state => chat.human;
  int get nowMs => DateTime.now().millisecondsSinceEpoch;

  /// True when one of this chat's world books exposes an AI-editable entry.
  ///
  /// Both the `memory` tool's action enum and the prompt prose that advertises
  /// that action read this. They used to compute it in two places with two
  /// copies of the same loop, and a mismatch meant the prose promised an
  /// action the schema rejected: the model called it, the tool refused, and a
  /// whole pass was resent to retry.
  bool get editableWorld {
    try {
      for (final id in chat.persona.worldBookIds ?? const <String>[]) {
        final book = worldBooks.byId(id);
        if (book == null) continue;
        if (book.entries.any((entry) => entry.aiEditable && entry.enabled)) {
          return true;
        }
      }
    } catch (_) {}
    return false;
  }
}

Map<String, dynamic> p(String type, String desc, {List<String>? values}) =>
    {'type': type, 'description': desc, if (values != null) 'enum': values};

Map<String, dynamic> arr(String desc) => {
      'type': 'array',
      'items': {'type': 'string'},
      'description': desc,
    };

String strArg(Map<String, dynamic> a, String k, [String d = '']) =>
    (a[k] ?? d).toString();

int intArg(Map<String, dynamic> a, String k, int d) =>
    a[k] is num ? (a[k] as num).toInt() : (int.tryParse('${a[k] ?? ''}') ?? d);

double numArg(Map<String, dynamic> a, String k, double d) => a[k] is num
    ? (a[k] as num).toDouble()
    : (double.tryParse('${a[k] ?? ''}') ?? d);

String ago(int ms) {
  if (ms < 0) return 'just now';
  final m = ms ~/ 60000;
  if (m < 1) return '${ms ~/ 1000}s';
  if (m < 90) return '${m}min';
  final h = m ~/ 60;
  if (h < 48) return '${h}h ${m % 60}min';
  return '${h ~/ 24}d ${h % 24}h';
}

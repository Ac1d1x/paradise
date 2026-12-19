import '../models.dart';

class ChatStatistics {
  int messageRevision = 0;
  final _stats = Expando<({int bytes, int outgoing})>();

  ({int bytes, int outgoing}) stats(Chat chat) {
    final cached = _stats[chat];
    if (cached != null) return cached;
    var bytes = 0, outgoing = 0;
    for (final message in chat.msgs) {
      bytes += (message.data['size'] as num?)?.toInt() ?? 0;
      if (message.out) outgoing++;
    }
    return _stats[chat] = (bytes: bytes, outgoing: outgoing);
  }

  void invalidate(Chat chat) {
    _stats[chat] = null;
    messageRevision++;
  }
}

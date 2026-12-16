Iterable<({Map map, String key, String path})> mediaFields(
    {required Map settings,
    required Iterable<Map> chats,
    required Iterable<Map> personas,
    required Iterable stickers}) sync* {
  Iterable<({Map map, String key, String path})> fields(
      Object? map, List<String> keys) sync* {
    if (map is! Map) return;
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.isNotEmpty) {
        yield (map: map, key: key, path: value);
      }
    }
  }

  yield* fields(settings, const ['wallpaperPath']);
  for (final chat in chats) {
    yield* fields(chat, const ['wallpaperPath']);
    yield* fields(chat['persona'], const ['avatarPath']);
    if (chat['msgs'] case final List messages) {
      for (final message in messages.whereType<Map>()) {
        yield* fields(message['data'], const ['path', 'thumb']);
      }
    }
  }
  for (final persona in personas) {
    yield* fields(persona, const ['avatarPath']);
  }
  {
    for (final sticker in stickers.whereType<Map>()) {
      if (sticker['kind'] != 'emoji') {
        yield* fields(sticker, const ['value', 'thumb']);
      }
    }
  }
}

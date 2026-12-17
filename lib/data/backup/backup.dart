/// Domain models and pure selection logic for unified Paradise v2 backups.
class BackupReport {
  BackupReport();

  int chats = 0;
  int messages = 0;
  int personas = 0;
  int stickers = 0;
  int memories = 0;
  int worldBooks = 0;
  int skills = 0;
  int settings = 0;
  bool human = false;
  int secrets = 0;
  bool ai = false;
  int tasks = 0;
  int files = 0;

  /// Records that were present in the file but could not be used. A backup that
  /// quietly drops half a conversation is worse than one that says which half.
  final List<String> warnings = [];

  bool get ok => warnings.isEmpty;

  /// Whether anything meaningful was restored or updated.
  bool get hasChanges =>
      chats > 0 ||
      personas > 0 ||
      stickers > 0 ||
      memories > 0 ||
      worldBooks > 0 ||
      skills > 0 ||
      human ||
      tasks > 0 ||
      settings > 0 ||
      ai ||
      secrets > 0;

  @override
  String toString() => 'chats=$chats messages=$messages personas=$personas '
      'stickers=$stickers memories=$memories worldBooks=$worldBooks '
      'skills=$skills settings=$settings human=$human secrets=$secrets '
      'ai=$ai tasks=$tasks files=$files warnings=${warnings.length}';
}

/// A parsed v2 backup document, held as plain maps so it can be inspected or
/// packed in a worker isolate without touching a live Store.
class BackupDoc {
  BackupDoc({
    required this.version,
    required this.appVersion,
    required this.exportedAt,
    required this.chats,
    required this.personas,
    required this.stickers,
    required this.memory,
    required this.human,
    required this.tasks,
    required this.settings,
    required this.ai,
    this.recall,
    this.speech,
    this.worldBooks,
    this.skills,
    this.secretPool,
  });

  final int version;
  final String appVersion;
  final DateTime? exportedAt;
  final List<Map<String, dynamic>> chats;
  final List<Map<String, dynamic>> personas;
  final Map<String, dynamic>? stickers;
  final Map<String, dynamic>? memory;
  final Map<String, dynamic>? recall;
  final Map<String, dynamic>? human;
  final List<dynamic>? tasks;
  final Map<String, dynamic> settings;
  final Map<String, dynamic>? ai;
  final Map<String, dynamic>? speech;
  final Map<String, dynamic>? worldBooks;
  final List<Map<String, dynamic>>? skills;

  /// Provider id -> list of serialized API key pool entries. Only populated
  /// when the user explicitly opts in during a manual local export.
  final Map<String, dynamic>? secretPool;

  int get messageCount =>
      chats.fold(0, (n, c) => n + ((c['msgs'] as List?)?.length ?? 0));
}

/// Picks the chats to keep.
///
/// With [overwrite] off a chat already on the device wins, so restoring an old
/// backup cannot quietly replace a conversation the user has since added to.
({List<Map<String, dynamic>> take, List<String> skipped}) selectChats(
  BackupDoc doc,
  Iterable<String> existingIds, {
  required bool overwrite,
}) {
  final have = existingIds.toSet();
  final take = <Map<String, dynamic>>[];
  final skipped = <String>[];
  for (final c in doc.chats) {
    final id = c['id'];
    if (id is! String || id.isEmpty) {
      skipped.add('a chat with no id');
      continue;
    }
    if (!overwrite && !have.add(id)) {
      skipped.add('chat $id, already here');
      continue;
    }
    take.add(c);
  }
  return (take: take, skipped: skipped);
}

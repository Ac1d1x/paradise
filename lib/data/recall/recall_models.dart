const globalRecallScope = 'global';

enum RecallKind { fact, preference, event, relation }

class RecallAtom {
  const RecallAtom({
    required this.id,
    required this.scope,
    required this.kind,
    required this.text,
    this.triggers = const [],
    this.locked = false,
    this.alwaysOn = false,
    this.version = 1,
    this.topicId,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id, scope, text;
  final RecallKind kind;
  final List<String> triggers;
  final bool locked, alwaysOn;
  final int version, createdAt, updatedAt;

  /// Optional membership in a [RecallTopic]. Null for ungrouped cards.
  final String? topicId;

  RecallAtom copyWith({
    String? text,
    List<String>? triggers,
    bool? locked,
    bool? alwaysOn,
    int? version,
    Object? topicId = _sentinel,
    int? updatedAt,
  }) =>
      RecallAtom(
        id: id,
        scope: scope,
        kind: kind,
        text: text ?? this.text,
        triggers: triggers ?? this.triggers,
        locked: locked ?? this.locked,
        alwaysOn: alwaysOn ?? this.alwaysOn,
        version: version ?? this.version,
        topicId: topicId == _sentinel ? this.topicId : topicId as String?,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  static const _sentinel = Object();

  Map<String, dynamic> toJson() => {
        'id': id,
        'scope': scope,
        'kind': kind.name,
        'text': text,
        'triggers': triggers,
        'locked': locked,
        'alwaysOn': alwaysOn,
        'version': version,
        if (topicId != null) 'topicId': topicId,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  static RecallAtom fromJson(Map<String, dynamic> json) {
    final rawTopic = json['topicId'];
    final topic = rawTopic is String ? rawTopic.trim() : null;
    final atom = RecallAtom(
      id: json['id'] as String,
      scope: json['scope'] as String,
      kind: RecallKind.values.byName(json['kind'] as String),
      text: json['text'] as String,
      triggers: List.unmodifiable((json['triggers'] as List).cast<String>()),
      locked: json['locked'] as bool,
      alwaysOn: json['alwaysOn'] as bool,
      version: json['version'] as int,
      topicId: topic == null || topic.isEmpty ? null : topic,
      createdAt: json['createdAt'] as int,
      updatedAt: json['updatedAt'] as int,
    );
    if (atom.id.isEmpty ||
        atom.scope.isEmpty ||
        atom.text.trim().isEmpty ||
        atom.text.runes.length > 600 ||
        atom.version < 1 ||
        atom.triggers.length > 16 ||
        atom.triggers.any((t) => t.runes.length > 60)) {
      throw const FormatException('Invalid recall atom');
    }
    return atom;
  }
}

class RecallTopic {
  const RecallTopic({
    required this.id,
    required this.scope,
    required this.name,
    this.summary = '',
    required this.updatedAt,
    this.version = 1,
  });

  final String id, scope, name, summary;
  final int updatedAt, version;

  Map<String, dynamic> toJson() => {
        'id': id,
        'scope': scope,
        'name': name,
        'summary': summary,
        'updatedAt': updatedAt,
        'version': version,
      };

  static RecallTopic fromJson(Map<String, dynamic> json) {
    final topic = RecallTopic(
      id: json['id'] as String,
      scope: json['scope'] as String,
      name: json['name'] as String,
      summary: json['summary'] as String? ?? '',
      updatedAt: json['updatedAt'] as int,
      version: json['version'] as int? ?? 1,
    );
    if (topic.id.isEmpty ||
        topic.scope.isEmpty ||
        topic.name.trim().isEmpty ||
        topic.name.runes.length > 80 ||
        topic.summary.runes.length > 240 ||
        topic.version < 1) {
      throw const FormatException('Invalid recall topic');
    }
    return topic;
  }
}

class RecallProfile {
  const RecallProfile(
    this.scope, {
    this.core = '',
    this.monologue = '',
    this.distilledThrough = '',
    this.distilledAt = 0,
    this.version = 1,
  });

  final String scope, core, monologue, distilledThrough;
  final int distilledAt, version;

  Map<String, dynamic> toJson() => {
        'scope': scope,
        'core': core,
        'monologue': monologue,
        'distilledThrough': distilledThrough,
        'distilledAt': distilledAt,
        'version': version,
      };

  static RecallProfile fromJson(Map<String, dynamic> json) {
    final profile = RecallProfile(
      json['scope'] as String,
      core: json['core'] as String,
      monologue: json['monologue'] as String,
      distilledThrough: json['distilledThrough'] as String,
      distilledAt: json['distilledAt'] as int,
      version: json['version'] as int,
    );
    if (profile.scope.isEmpty ||
        profile.core.runes.length > 250 ||
        profile.monologue.runes.length > 200 ||
        profile.version < 1 ||
        (profile.scope == globalRecallScope &&
            (profile.monologue.isNotEmpty ||
                profile.distilledThrough.isNotEmpty))) {
      throw const FormatException('Invalid recall profile');
    }
    return profile;
  }
}

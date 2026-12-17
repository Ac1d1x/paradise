enum MemoryAccess {
  full,
  readGlobal,
  isolated,
  off;

  bool get readsRole => this != off;
  bool get readsGlobal => this == full || this == readGlobal;
  bool get writesGlobal => this == full;

  static MemoryAccess parse(Object? value) => values.asNameMap()[value] ?? full;
}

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
    required this.createdAt,
    required this.updatedAt,
  });

  final String id, scope, text;
  final RecallKind kind;
  final List<String> triggers;
  final bool locked, alwaysOn;
  final int version, createdAt, updatedAt;

  static int limit(String scope) => scope == globalRecallScope ? 200 : 150;

  Map<String, dynamic> toJson() => {
        'id': id,
        'scope': scope,
        'kind': kind.name,
        'text': text,
        'triggers': triggers,
        'locked': locked,
        'alwaysOn': alwaysOn,
        'version': version,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  static RecallAtom fromJson(Map<String, dynamic> json) {
    final atom = RecallAtom(
      id: json['id'] as String,
      scope: json['scope'] as String,
      kind: RecallKind.values.byName(json['kind'] as String),
      text: json['text'] as String,
      triggers: List.unmodifiable((json['triggers'] as List).cast<String>()),
      locked: json['locked'] as bool,
      alwaysOn: json['alwaysOn'] as bool,
      version: json['version'] as int,
      createdAt: json['createdAt'] as int,
      updatedAt: json['updatedAt'] as int,
    );
    if (atom.id.isEmpty ||
        atom.scope.isEmpty ||
        atom.text.trim().isEmpty ||
        atom.text.runes.length > 200 ||
        atom.version < 1 ||
        atom.triggers.length > 12 ||
        atom.triggers.any((t) => t.runes.length > 60)) {
      throw const FormatException('Invalid recall atom');
    }
    return atom;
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

import '../preference_load.dart';
import '../backup/backup.dart';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme.dart' show avatarColorCount;
import '../models.dart';

/// User persona cards and the locks that choose which card a chat uses.
///
/// The store facade only forwards to this class. All persistence stays here so
/// a card edit is testable without the chat runtime.
class PersonaStore with PreferenceLoad {
  PersonaStore({
    required this.prefs,
    required Iterable<Chat> Function() chats,
    required String Function() nextId,
    required void Function() notify,
    required void Function() backupDirty,
    required void Function(Chat) saveChat,
  })  : _chats = chats,
        _nextId = nextId,
        _notify = notify,
        _backupDirty = backupDirty,
        _saveChat = saveChat;

  final SharedPreferences prefs;
  final Iterable<Chat> Function() _chats;
  final String Function() _nextId;
  final void Function() _notify;
  final void Function() _backupDirty;
  final void Function(Chat) _saveChat;

  final List<UserPersona> personas = [];
  String _activePersonaId = '';
  String? _defaultPersonaId;

  /// AI persona name -> ids of my cards locked to it.
  final Map<String, List<String>> charLocks = {};

  /// Stands in while the store has no cards at all, so the UI never has to
  /// null-check the card it is editing.
  final UserPersona _placeholder = UserPersona(id: '', name: 'You');

  /// The bio stays a short blurb shown on the profile; it is never injected.
  String userBio = '';

  Map<String, dynamic> exportSelection() => {
        'active': activePersona.id,
        'default': defaultPersona?.id,
        'locks': {
          for (final lock in charLocks.entries) lock.key: [...lock.value]
        },
      };

  List<Map<String, dynamic>> exportBackup() =>
      [for (final p in personas) p.toJson()];
  void importBackup(BackupDoc doc, BackupReport report,
      {required bool overwrite}) {
    final hadCards = personas.isNotEmpty;
    if (!loadReliable && !overwrite) {
      report.warnings.add('Local persona cards are incomplete');
      return;
    }
    final bio = doc.settings['userBio'];
    if (bio is String &&
        (overwrite || !prefs.containsKey('userBio') && bio != userBio)) {
      setProfile(bio: bio);
      report.settings++;
    }
    final incoming = <String, UserPersona>{};
    var complete = true;
    for (final j in doc.personas) {
      try {
        final p = UserPersona.fromJson(j);
        if (p.id.isEmpty || incoming.containsKey(p.id)) {
          throw const FormatException();
        }
        incoming[p.id] = p;
      } catch (_) {
        report.warnings.add('a persona card, could not be read');
        complete = false;
      }
    }
    if (!loadReliable && (!complete || incoming.isEmpty)) return;
    if (!loadReliable) {
      personas.clear();
      charLocks.clear();
      loadReliable = true;
    }
    for (final p in incoming.values) {
      final at = personas.indexWhere((e) => e.id == p.id);
      if (at >= 0 && !overwrite) {
        report.warnings.add('persona ${p.id}, already here');
        continue;
      }
      if (at >= 0) {
        personas[at] = p;
      } else {
        personas.add(p);
      }
      report.personas++;
    }
    final selection = doc.settings['personaSelection'];
    if (complete && selection is Map) {
      if (overwrite || !hadCards) {
        final active = selection['active'];
        final fallback = selection['default'];
        if (active is String && incoming.containsKey(active)) {
          _activePersonaId = active;
        }
        _defaultPersonaId = fallback is String && incoming.containsKey(fallback)
            ? fallback
            : null;
      }
      if (selection['locks'] case final Map locks) {
        if (overwrite) charLocks.clear();
        for (final item in locks.entries) {
          final ids = item.value;
          if (ids is! List || item.key is! String) continue;
          final valid =
              ids.whereType<String>().where(incoming.containsKey).toSet();
          if (valid.isNotEmpty) {
            charLocks.putIfAbsent(item.key as String, valid.toList);
          }
        }
      }
    }
    if (report.personas > 0 || selection is Map) savePersonas();
  }

  void load() {
    final raw = readPref<String>(prefs, 'userPersonas');
    if (raw != null) {
      try {
        for (final j in jsonDecode(raw) as List) {
          try {
            if (j is! Map) throw const FormatException('Invalid persona');
            final p = UserPersona.fromJson(j.cast<String, dynamic>());
            if (p.id.isEmpty || _byId(p.id) != null) {
              throw const FormatException('Invalid persona ID');
            }
            personas.add(p);
          } catch (_) {
            loadReliable = false;
            // skip the broken card, keep the rest
          }
        }
      } catch (_) {
        loadReliable = false;
        personas.clear();
      }
    }

    // Older builds only had a name, a bio and a photo; fold those into the
    // very first card rather than losing what the user already wrote.
    if (personas.isEmpty && loadReliable) {
      final name = readPref<String>(prefs, 'userName') ??
          readPref<String>(prefs, 'user');
      final avatar = readPref<String>(prefs, 'userAvatar') ?? '';
      if (name != null || avatar.isNotEmpty) {
        final card = UserPersona(
          id: _nextId(),
          name: (name == null || name.trim().isEmpty) ? 'You' : name.trim(),
          description: readPref<String>(prefs, 'userBio') ?? '',
          avatarPath: avatar,
          color: 4,
        );
        personas.add(card);
        _activePersonaId = card.id;
        _defaultPersonaId = card.id;
        _savePersonas();
        userBio = card.description;
      }
    }

    userBio = readPref<String>(prefs, 'userBio') ?? userBio;
    _defaultPersonaId = readPref<String>(prefs, 'defaultPersona');
    final wanted = readPref<String>(prefs, 'activePersona');
    if (wanted != null && personas.any((p) => p.id == wanted)) {
      _activePersonaId = wanted;
    } else if (!personas.any((p) => p.id == _defaultPersonaId)) {
      _defaultPersonaId = null;
      _activePersonaId = personas.isEmpty ? '' : personas.first.id;
    } else {
      _activePersonaId = _defaultPersonaId!;
    }
    final locks = readPref<String>(prefs, 'personaCharLocks');
    if (locks != null) {
      try {
        for (final e in (jsonDecode(locks) as Map).entries) {
          final ids = (e.value as List)
              .map((v) => v as String)
              .where((id) => personas.any((p) => p.id == id))
              .toList();
          if (ids.isNotEmpty) charLocks[e.key as String] = ids;
        }
      } catch (_) {
        loadReliable = false;
        charLocks.clear();
      }
    }
  }

  void _savePersonas() {
    if (!loadReliable) return;
    _backupDirty();
    prefs.setString(
        'userPersonas', jsonEncode(personas.map((e) => e.toJson()).toList()));
    prefs.setString('activePersona', _activePersonaId);
    if (_defaultPersonaId != null) {
      prefs.setString('defaultPersona', _defaultPersonaId!);
    } else {
      prefs.remove('defaultPersona');
    }
    prefs.setString('personaCharLocks', jsonEncode(charLocks));
  }

  /// Persists the current cards after another domain has mutated the list.
  void savePersonas() => _savePersonas();

  UserPersona get activePersona =>
      _byId(_activePersonaId) ??
      (personas.isEmpty ? _placeholder : personas.first);

  UserPersona? _byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final p in personas) {
      if (p.id == id) return p;
    }
    return null;
  }

  UserPersona? get defaultPersona => _byId(_defaultPersonaId);

  bool isDefault(String id) => _defaultPersonaId == id;

  /// Chat lock wins over character lock wins over the card in hand.
  UserPersona personaFor(Chat c) {
    final locked = _byId(c.personaId);
    if (locked != null) return locked;
    final byChar = _byId(_firstLockFor(c.persona.name));
    if (byChar != null) return byChar;
    final active = _byId(_activePersonaId);
    if (active != null) return active;
    return defaultPersona ?? (personas.isEmpty ? _placeholder : personas.first);
  }

  String? _firstLockFor(String charName) => charLocks[charName]
      ?.firstWhere((id) => _byId(id) != null, orElse: () => '');

  UserPersona createPersonaCard({String name = '', String description = ''}) {
    final card = UserPersona(
      id: _nextId(),
      name: name.trim(),
      description: description.trim(),
      color: personas.length % avatarColorCount,
    );
    personas.add(card);
    _activePersonaId = card.id;
    _savePersonas();
    _notify();
    return card;
  }

  void updatePersonaCard(String id, void Function(UserPersona p) patch) {
    final card = _byId(id);
    if (card == null) return;
    patch(card);
    _savePersonas();
    _notify();
  }

  UserPersona duplicatePersonaCard(String id) {
    final src = _byId(id);
    if (src == null) return activePersona;
    final copy = src.copyWith(name: '${src.name} copy');
    final card = UserPersona(
        id: _nextId(),
        name: copy.name,
        title: copy.title,
        description: copy.description,
        avatarPath: copy.avatarPath,
        color: copy.color,
        position: copy.position,
        depth: copy.depth,
        role: copy.role);
    personas.add(card);
    _activePersonaId = card.id;
    _savePersonas();
    _notify();
    return card;
  }

  void deletePersonaCard(String id) {
    personas.removeWhere((p) => p.id == id);
    for (final ids in charLocks.values) {
      ids.remove(id);
    }
    charLocks.removeWhere((_, ids) => ids.isEmpty);
    for (final c in _chats()) {
      if (c.personaId == id) {
        c.personaId = null;
        c.touch();
      }
    }
    if (_defaultPersonaId == id) _defaultPersonaId = null;
    if (_activePersonaId == id) {
      _activePersonaId = personas.isEmpty ? '' : personas.first.id;
    }
    _savePersonas();
    _notify();
  }

  void selectPersona(String id) {
    if (_byId(id) == null) return;
    _activePersonaId = id;
    _savePersonas();
    _notify();
  }

  void toggleDefaultPersona(String id) {
    if (_byId(id) == null) return;
    _defaultPersonaId = _defaultPersonaId == id ? null : id;
    _savePersonas();
    _notify();
  }

  void toggleChatLock(Chat c, String id) {
    c.personaId = c.personaId == id ? null : id;
    _saveChat(c);
  }

  void toggleCharLock(String charName, String id) {
    final ids = charLocks.putIfAbsent(charName, () => []);
    if (ids.contains(id)) {
      ids.remove(id);
    } else {
      ids.add(id);
    }
    if (ids.isEmpty) charLocks.remove(charName);
    _savePersonas();
    _notify();
  }

  List<UserPersona> lockedTo(String charName) {
    final out = <UserPersona>[];
    for (final id in charLocks[charName] ?? const <String>[]) {
      final p = _byId(id);
      if (p != null) out.add(p);
    }
    return out;
  }

  String get userName =>
      activePersona.name.trim().isEmpty ? 'You' : activePersona.name.trim();
  String get userAvatar => activePersona.avatarPath;

  void setProfile({String? name, String? bio}) {
    if (name != null) {
      final card = activePersona;
      card.name = name.trim().isEmpty ? 'You' : name.trim();
      _savePersonas();
    }
    if (bio != null) {
      userBio = bio.trim();
      _backupDirty();
    }
    prefs.setString('userBio', userBio);
    _notify();
  }

  void setAvatar(String path) {
    final card = personas.isEmpty ? createPersonaCard() : activePersona;
    card.avatarPath = path;
    _savePersonas();
    _notify();
  }
}

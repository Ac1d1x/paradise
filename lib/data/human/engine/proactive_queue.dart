import 'dart:math' show max;

import '../../models.dart';
import '../human_models.dart';

/// Three clear reasons to initiate a message.
enum ProactiveType { reminder, greeting, checkin }

ProactiveType proactiveTypeOf(String? raw) => switch (raw) {
      'reminder' => ProactiveType.reminder,
      'greeting' => ProactiveType.greeting,
      _ => ProactiveType.checkin,
    };

String proactiveWire(ProactiveType type) => switch (type) {
      ProactiveType.reminder => 'reminder',
      ProactiveType.greeting => 'greeting',
      ProactiveType.checkin => 'check_in',
    };

String templateFor(ProactiveType type) => switch (type) {
      ProactiveType.reminder =>
        'Type reminder. Something the user asked you to remember is due. Say it naturally.',
      ProactiveType.greeting =>
        'Type greeting. It is a fixed greeting time. Say hello the way you normally would.',
      ProactiveType.checkin =>
        'Type check-in. It has been quiet for a while. Reach out gently in your own tone.',
    };

enum TaskStatus { pending, suspended, firing, done, skipped, cancelled, failed }

class ScheduledTask {
  ScheduledTask({
    required this.id,
    required this.chatId,
    required this.fireAt,
    required this.prompt,
    required this.createdAt,
    this.condition = 'always',
    this.type = ProactiveType.checkin,
    this.status = TaskStatus.pending,
    this.failures = 0,
    this.urgent = false,
    this.note = '',
    this.firedAt = 0,
    this.tag = '',
  });

  final String id;
  final String chatId;
  int fireAt;
  String prompt;
  final int createdAt;
  String condition;
  ProactiveType type;
  TaskStatus status;
  int failures;
  bool urgent;
  String note;
  int firedAt;
  String tag;

  bool get open =>
      status == TaskStatus.pending || status == TaskStatus.suspended;

  Map<String, dynamic> toJson() => {
        'id': id,
        'chatId': chatId,
        'fireAt': fireAt,
        'prompt': prompt,
        'createdAt': createdAt,
        'condition': condition,
        'type': proactiveWire(type),
        'status': status.name,
        'failures': failures,
        'urgent': urgent,
        'note': note,
        'firedAt': firedAt,
        if (tag.isNotEmpty) 'tag': tag,
      };

  factory ScheduledTask.fromJson(Map<String, dynamic> j) => ScheduledTask(
        id: j['id'] as String,
        chatId: j['chatId'] as String,
        fireAt: (j['fireAt'] as num).toInt(),
        prompt: j['prompt'] as String? ?? '',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        condition: j['condition'] as String? ?? 'always',
        type: proactiveTypeOf(j['type'] as String?),
        status: TaskStatus.values.firstWhere(
          (e) => e.name == j['status'],
          orElse: () => TaskStatus.pending,
        ),
        failures: (j['failures'] as num?)?.toInt() ?? 0,
        urgent: j['urgent'] as bool? ?? false,
        note: j['note'] as String? ?? '',
        firedAt: (j['firedAt'] as num?)?.toInt() ?? 0,
        tag: j['tag'] as String? ?? '',
      );
}

enum Verdict { fire, defer, skip }

class Gate {
  const Gate(this.verdict, this.reason, {this.until = 0});
  final Verdict verdict;
  final String reason;
  final int until;
}

/// The single proactive queue and gating policy.
class Scheduler {
  final List<ScheduledTask> tasks = [];
  var _seq = 0;

  String _id() =>
      't${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${_seq++}';

  ScheduledTask schedule({
    required String chatId,
    required int delayMs,
    required String prompt,
    String condition = 'always',
    ProactiveType type = ProactiveType.checkin,
    bool urgent = false,
    int? now,
  }) {
    final t = now ?? DateTime.now().millisecondsSinceEpoch;
    final task = ScheduledTask(
      id: _id(),
      chatId: chatId,
      fireAt: t + max(0, delayMs),
      prompt: prompt.trim(),
      createdAt: t,
      condition: condition.trim().isEmpty ? 'always' : condition.trim(),
      type: type,
      urgent: urgent,
    );
    tasks.add(task);
    return task;
  }

  ScheduledTask? byId(String id) => tasks.where((t) => t.id == id).firstOrNull;

  List<ScheduledTask> open({String? chatId}) => [
        for (final t in tasks)
          if (t.open && (chatId == null || t.chatId == chatId)) t
      ]..sort((a, b) => a.fireAt.compareTo(b.fireAt));

  bool cancel(String id, {String reason = 'cancelled by the assistant'}) {
    final t = byId(id);
    if (t == null || !t.open) return false;
    t.status = TaskStatus.cancelled;
    t.note = reason;
    return true;
  }

  bool modify(String id,
      {int? delayMs, String? prompt, String? condition, int? now}) {
    final t = byId(id);
    if (t == null || !t.open) return false;
    final base = now ?? DateTime.now().millisecondsSinceEpoch;
    if (delayMs != null) t.fireAt = base + max(0, delayMs);
    if (prompt != null && prompt.trim().isNotEmpty) t.prompt = prompt.trim();
    if (condition != null && condition.trim().isNotEmpty) {
      t.condition = condition.trim();
    }
    t.status = TaskStatus.pending;
    t.note = 'modified';
    return true;
  }

  /// A user message parks optional follow-ups so the reply can reconsider them.
  /// Explicit reminders are never parked or dropped by normal chat.
  int suspendForChat(String chatId) {
    var n = 0;
    for (final t in tasks) {
      if (t.chatId == chatId &&
          t.status == TaskStatus.pending &&
          t.type != ProactiveType.reminder) {
        t.status = TaskStatus.suspended;
        n++;
      }
    }
    return n;
  }

  int settleSuspended(String chatId) {
    var n = 0;
    for (final t in tasks) {
      if (t.chatId == chatId &&
          t.status == TaskStatus.suspended &&
          t.type != ProactiveType.reminder) {
        t.status = TaskStatus.cancelled;
        t.note = 'user replied, not renewed';
        n++;
      }
    }
    return n;
  }

  List<ScheduledTask> due(int now) => [
        for (final t in tasks)
          if (t.status == TaskStatus.pending && t.fireAt <= now) t
      ];

  bool conditionHolds(ScheduledTask t, HumanState s, int now) {
    final c = t.condition.toLowerCase();
    if (c.isEmpty || c == 'always') return true;
    for (final part in c.split(RegExp(r'[,&+]|\band\b'))) {
      switch (part.trim()) {
        case 'user_silent':
        case 'silent':
          if (s.lastUserAt > t.createdAt) return false;
        case 'user_active':
          if (now - s.lastUserAt > 10 * 60 * 1000) return false;
        case 'ai_free':
          final eff = s.effective(now);
          if (eff == StatusKind.away || eff == StatusKind.dnd) return false;
      }
    }
    return true;
  }

  Gate gate(ScheduledTask t, HumanState s, HumanSettings cfg, int now,
      {int? maxConsecutive}) {
    final isClingy = t.tag.startsWith('clingy:');
    if (!cfg.proactive && !isClingy && t.type != ProactiveType.reminder) {
      return const Gate(Verdict.skip, 'proactive messages are switched off');
    }
    if (!conditionHolds(t, s, now)) {
      return const Gate(Verdict.skip, 'condition no longer holds');
    }
    final cap = maxConsecutive ?? cfg.maxConsecutive;
    if (s.consecutiveProactive >= cap && !t.urgent) {
      return Gate(Verdict.skip,
          'reached $cap proactive messages in a row, waiting for the user');
    }
    if (cfg.dnd) return const Gate(Verdict.skip, 'do not disturb is on');
    if (cfg.inQuietHours(now) && !(t.urgent && cfg.allowUrgent)) {
      return Gate(Verdict.defer, 'quiet hours', until: _quietEnd(now, cfg));
    }
    if (s.effective(now) == StatusKind.dnd) {
      return Gate(Verdict.defer, 'status is dnd', until: now + 30 * 60000);
    }
    return const Gate(Verdict.fire, 'ok');
  }

  int _quietEnd(int now, HumanSettings cfg) {
    final d = DateTime.fromMillisecondsSinceEpoch(now);
    var end = DateTime(
        d.year, d.month, d.day, cfg.quietEnd ~/ 60, cfg.quietEnd % 60);
    if (!end.isAfter(d)) end = end.add(const Duration(days: 1));
    return end.millisecondsSinceEpoch;
  }

  List<ScheduledTask> autoTasks({
    required String chatId,
    required HumanState s,
    required HumanSettings cfg,
    required int now,
    Persona? persona,
  }) {
    final out = <ScheduledTask>[];
    final d = DateTime.fromMillisecondsSinceEpoch(now);
    final day = '${d.year}-${d.month}-${d.day}';
    final minute = d.hour * 60 + d.minute;
    void add(String key, ProactiveType type, String prompt) {
      s.autoKeys.add(key);
      out.add(schedule(
          chatId: chatId,
          delayMs: 0,
          prompt: prompt,
          type: type,
          now: now));
    }

    if (cfg.proactive) {
      if (cfg.greetMorning &&
          !s.autoKeys.contains('$day:morning') &&
          minute >= cfg.morningAt &&
          minute < cfg.morningAt + 180) {
        add('$day:morning', ProactiveType.greeting, 'Good morning greeting.');
      }
      if (cfg.greetEvening &&
          !s.autoKeys.contains('$day:evening') &&
          minute >= cfg.eveningAt &&
          minute < cfg.eveningAt + 180) {
        add('$day:evening', ProactiveType.greeting, 'Good evening greeting.');
      }
      if (s.lastUserAt > 0 &&
          now - s.lastUserAt > cfg.icebreakDays * 86400000 &&
          !s.autoKeys.contains('ice:${s.lastUserAt}')) {
        add('ice:${s.lastUserAt}', ProactiveType.checkin,
            'It has been ${(now - s.lastUserAt) ~/ 86400000} days since the last chat.');
      }
    }

    if (persona != null && persona.clingy && s.lastUserAt > 0) {
      final interval = persona.clingySilentMin * 60000;
      final silentFor = now - max(s.lastUserAt, s.lastAiAt);
      final tag = 'clingy:$chatId';
      if (interval > 0 &&
          silentFor >= interval &&
          !tasks.any((t) => t.open && t.tag == tag) &&
          (!persona.clingyCap || s.consecutiveProactive < persona.clingyMax)) {
        final task = schedule(
          chatId: chatId,
          delayMs: 0,
          prompt:
              'The user has been quiet for about ${persona.clingySilentMin} minutes. Check in naturally in your own tone.',
          condition: 'user_silent',
          type: ProactiveType.checkin,
          now: now,
        )..tag = tag;
        out.add(task);
      }
    }

    s.autoKeys.removeWhere((k) => !k.startsWith(day) && !k.startsWith('ice:'));
    return out;
  }

  void trim() {
    final done = tasks.where((t) => !t.open).toList();
    if (done.length <= 60) return;
    done.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    for (final t in done.take(done.length - 60)) {
      tasks.remove(t);
    }
  }

  List<Map<String, dynamic>> toJson() => [for (final t in tasks) t.toJson()];

  void loadJson(List<dynamic> raw) {
    tasks
      ..clear()
      ..addAll([
        for (final e in raw)
          ScheduledTask.fromJson(Map<String, dynamic>.from(e as Map))
      ]);
    for (final t in tasks) {
      if (t.status == TaskStatus.firing) t.status = TaskStatus.pending;
    }
  }

  int mergeJson(List<dynamic> raw) {
    final known = tasks.map((t) => t.id).toSet();
    var added = 0;
    for (final e in raw) {
      try {
        final task =
            ScheduledTask.fromJson(Map<String, dynamic>.from(e as Map));
        if (!known.add(task.id)) continue;
        if (task.status == TaskStatus.firing) task.status = TaskStatus.pending;
        tasks.add(task);
        added++;
      } catch (_) {}
    }
    return added;
  }
}

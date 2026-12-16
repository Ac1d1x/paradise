import 'dart:math' show Random, max;

import '../../models.dart' show ProactiveFreq;
import '../human_models.dart';

/// Two clean proactive reasons: explicit `remind` reminders and organic
/// per-persona check-ins.
enum ProactiveType { reminder, checkin }

ProactiveType proactiveTypeOf(String? raw) => switch (raw) {
      'reminder' => ProactiveType.reminder,
      _ => ProactiveType.checkin,
    };

String proactiveWire(ProactiveType type) => switch (type) {
      ProactiveType.reminder => 'reminder',
      ProactiveType.checkin => 'check_in',
    };

String templateFor(ProactiveType type) => switch (type) {
      ProactiveType.reminder =>
        'Something the user asked you to remind them about is due now. Bring it up naturally in your own voice.',
      ProactiveType.checkin =>
        'It has been quiet for a while. Reach out naturally based on the time of day, your recent chat, external memory, and inner monologue — or reply empty if this is not a good moment.',
    };

enum TaskStatus { pending, firing, done, cancelled, failed }

class ScheduledTask {
  ScheduledTask({
    required this.id,
    required this.chatId,
    required this.fireAt,
    required this.prompt,
    required this.createdAt,
    this.type = ProactiveType.reminder,
    this.status = TaskStatus.pending,
    this.failures = 0,
    this.urgent = false,
    this.note = '',
    this.firedAt = 0,
  });

  final String id;
  final String chatId;
  int fireAt;
  String prompt;
  final int createdAt;
  ProactiveType type;
  TaskStatus status;
  int failures;
  bool urgent;
  String note;
  int firedAt;

  bool get open => status == TaskStatus.pending;

  Map<String, dynamic> toJson() => {
        'id': id,
        'chatId': chatId,
        'fireAt': fireAt,
        'prompt': prompt,
        'createdAt': createdAt,
        'type': proactiveWire(type),
        'status': status.name,
        'failures': failures,
        if (urgent) 'urgent': true,
        if (note.isNotEmpty) 'note': note,
        if (firedAt > 0) 'firedAt': firedAt,
      };

  factory ScheduledTask.fromJson(Map<String, dynamic> j) => ScheduledTask(
        id: j['id'] as String,
        chatId: j['chatId'] as String,
        fireAt: (j['fireAt'] as num).toInt(),
        prompt: j['prompt'] as String? ?? '',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        type: proactiveTypeOf(j['type'] as String?),
        status: TaskStatus.values.firstWhere(
          (e) => e.name == j['status'],
          orElse: () => TaskStatus.cancelled,
        ),
        failures: (j['failures'] as num?)?.toInt() ?? 0,
        urgent: j['urgent'] as bool? ?? false,
        note: j['note'] as String? ?? '',
        firedAt: (j['firedAt'] as num?)?.toInt() ?? 0,
      );
}

enum Verdict { fire, defer, skip }

class Gate {
  const Gate(this.verdict, this.reason, {this.until = 0});
  final Verdict verdict;
  final String reason;
  final int until;
}

/// Computes the next jittered organic check-in timestamp for a persona,
/// automatically shifting past quiet hours with a natural wake offset.
int nextCheckinTargetMs({
  required ProactiveFreq freq,
  required int baseMs,
  required HumanSettings cfg,
  Random? rng,
}) {
  final r = rng ?? Random();
  final (minMin, maxMin) = switch (freq) {
    ProactiveFreq.frequent => (40, 90),
    ProactiveFreq.occasional => (8 * 60, 20 * 60),
    ProactiveFreq.off => (0, 0),
  };
  if (maxMin <= 0) return 0;
  final delayMin = minMin + r.nextInt(maxMin - minMin + 1);
  var target = baseMs + delayMin * 60000;
  if (cfg.inQuietHours(target)) {
    target = cfg.quietEndMs(target) + (5 + r.nextInt(21)) * 60000;
  }
  return target;
}

/// Persisted queue of explicit reminders and unified gating policy.
class Scheduler {
  final List<ScheduledTask> tasks = [];
  var _seq = 0;

  String _id() =>
      't${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${_seq++}';

  ScheduledTask schedule({
    required String chatId,
    required int delayMs,
    required String prompt,
    ProactiveType type = ProactiveType.reminder,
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

  bool cancel(String id, {String reason = 'cancelled'}) {
    final t = byId(id);
    if (t == null || !t.open) return false;
    t.status = TaskStatus.cancelled;
    t.note = reason;
    return true;
  }

  List<ScheduledTask> due(int now) => [
        for (final t in tasks)
          if (t.status == TaskStatus.pending && t.fireAt <= now) t
      ];

  Gate gate(ScheduledTask t, HumanState s, HumanSettings cfg, int now) {
    if (!cfg.enabled || !cfg.proactive) {
      return const Gate(Verdict.skip, 'proactive messages are off');
    }
    if (t.type == ProactiveType.checkin &&
        s.consecutiveProactive >= cfg.maxConsecutive) {
      return Gate(Verdict.skip,
          'reached ${cfg.maxConsecutive} proactive turns in a row');
    }
    if (cfg.inQuietHours(now) && !t.urgent) {
      return Gate(Verdict.defer, 'quiet hours', until: cfg.quietEndMs(now));
    }
    return const Gate(Verdict.fire, 'ok');
  }

  void trim() {
    final done = tasks.where((t) => !t.open && t.status != TaskStatus.firing).toList();
    if (done.length <= 30) return;
    done.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    for (final t in done.take(done.length - 30)) {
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
      if (t.status == TaskStatus.firing) t.status = TaskStatus.failed;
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
        if (task.status == TaskStatus.firing) task.status = TaskStatus.failed;
        tasks.add(task);
        added++;
      } catch (_) {}
    }
    return added;
  }
}

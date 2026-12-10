import 'dart:math';

export '../conversation/tool_permission.dart' show ToolPerm, permOf;

// Settings, randomness and the per chat state of the humanized assistant.

T _enum<T extends Enum>(List<T> values, Object? raw, T fallback) => values.firstWhere((e) => e.name == raw, orElse: () => fallback);

double _d(Object? v, double f) => (v as num?)?.toDouble() ?? f;
int _i(Object? v, int f) => (v as num?)?.toInt() ?? f;
bool _b(Object? v, bool f) => v as bool? ?? f;
String _s(Object? v, String f) => v as String? ?? f;

/// Every knob the user can reach from Settings > Humanize.
class HumanSettings {
  HumanSettings();

  // master switches
  bool enabled = true;

  /// Kept as an opt-in for the pretty transfer/red-packet card. There is no
  /// balance behind it: the card is a sentiment, not a ledger.
  bool transferCards = true;

  /// The companion's own tool sub-switch. The performance engine can stay on
  /// while this is off, which is the true zero-tool companion mode.
  bool toolsEnabled = true;

  // <i-br> and randomness
  bool br = true;
  int brDefaultMs = 600;

  /// How the engine computes the pause between bubbles: `byLength` estimates
  /// from the bubble's character count, `fixed` always uses [brDefaultMs].
  /// Unknown values from a future/older build fall back to `byLength`.
  String pauseMode = 'byLength';

  /// read time before the first bubble of a turn
  int replyDelayMs = 1500;

  /// global multiplier on every inter bubble pause
  double paceScale = 1.0;
  double randomRange = 0.2;

  /// null draws a fresh sequence each turn, a number replays the same dice for
  /// the same chat and turn counter so a run can be reproduced.
  int? seed;
  /// 0 normal, 1 loose (fewer full stops, more ellipses), 2 minimal
  int punct = 0;

  /// How long to collect rapid-fire user messages before asking the model
  /// once. Zero disables the wait.
  int inboundDebounceMs = 1500;

  /// `personaOnly` leaves relationship style entirely to the character card.
  /// `milestone` lets the discrete stage advance on interaction milestones.
  StageMode stageMode = StageMode.personaOnly;

  // proactive messages
  bool proactive = true;
  int maxConsecutive = 3;
  bool quiet = true;
  int quietStart = 23 * 60;
  int quietEnd = 8 * 60;
  bool dnd = false;
  bool allowUrgent = false;
  bool greetMorning = true;
  bool greetEvening = true;
  int morningAt = 8 * 60 + 30;
  int eveningAt = 22 * 60;
  int icebreakDays = 3;

  // stickers
  double stickerFreq = 0.35;
  bool aiSaveSticker = true;
  bool stickerOnly = true;

  // recall
  bool recall = true;
  int recallPerHour = 4;
  int recallWindowSec = 180;

  // tool permissions by tool name, absent means the default for its origin
  final Map<String, String> perms = {};

  /// MCP servers as plain maps, see McpServerConfig.
  List<Map<String, dynamic>> mcp = [];

  bool inQuietHours(int nowMs) {
    if (!quiet) return false;
    final d = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final m = d.hour * 60 + d.minute;
    if (quietStart == quietEnd) return false;
    return quietStart < quietEnd ? (m >= quietStart && m < quietEnd) : (m >= quietStart || m < quietEnd);
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'transferCards': transferCards,
        'toolsEnabled': toolsEnabled,
        'br': br,
        'brDefaultMs': brDefaultMs,
        'pauseMode': pauseMode,
        'replyDelayMs': replyDelayMs,
        'paceScale': paceScale,
        'randomRange': randomRange,
        'seed': seed,
        'punct': punct,
        'inboundDebounceMs': inboundDebounceMs,
        'stageMode': stageMode.name,
        'proactive': proactive,
        'maxConsecutive': maxConsecutive,
        'quiet': quiet,
        'quietStart': quietStart,
        'quietEnd': quietEnd,
        'dnd': dnd,
        'allowUrgent': allowUrgent,
        'greetMorning': greetMorning,
        'greetEvening': greetEvening,
        'morningAt': morningAt,
        'eveningAt': eveningAt,
        'icebreakDays': icebreakDays,
        'stickerFreq': stickerFreq,
        'aiSaveSticker': aiSaveSticker,
        'stickerOnly': stickerOnly,
        'recall': recall,
        'recallPerHour': recallPerHour,
        'recallWindowSec': recallWindowSec,
        'perms': perms,
        'mcp': mcp,
      };

  factory HumanSettings.fromJson(Map<String, dynamic> j) {
    final s = HumanSettings();
    s.enabled = _b(j['enabled'], s.enabled);
    // `wallet` was the old switch name; read it silently so an upgrade keeps
    // the user's transfer-card preference without ever resurrecting a balance.
    s.transferCards = _b(j['transferCards'], _b(j['wallet'], s.transferCards));
    s.toolsEnabled = _b(j['toolsEnabled'], s.toolsEnabled);
    s.br = _b(j['br'], s.br);
    s.brDefaultMs = _i(j['brDefaultMs'], s.brDefaultMs);
    final pauseMode = _s(j['pauseMode'], s.pauseMode);
    s.pauseMode =
        pauseMode == 'fixed' || pauseMode == 'byLength' ? pauseMode : 'byLength';
    s.replyDelayMs = _i(j['replyDelayMs'], s.replyDelayMs);
    s.paceScale = _d(j['paceScale'], s.paceScale);
    s.randomRange = _d(j['randomRange'], s.randomRange);
    s.seed = (j['seed'] as num?)?.toInt();
    s.punct = _i(j['punct'], s.punct);
    s.inboundDebounceMs = _i(j['inboundDebounceMs'], s.inboundDebounceMs).clamp(0, 4000);
    final stageMode = _s(j['stageMode'], s.stageMode.name);
    s.stageMode = StageMode.values.firstWhere(
      (mode) => mode.name == stageMode,
      orElse: () => StageMode.personaOnly,
    );
    s.proactive = _b(j['proactive'], s.proactive);
    s.maxConsecutive = _i(j['maxConsecutive'], s.maxConsecutive);
    s.quiet = _b(j['quiet'], s.quiet);
    s.quietStart = _i(j['quietStart'], s.quietStart);
    s.quietEnd = _i(j['quietEnd'], s.quietEnd);
    s.dnd = _b(j['dnd'], s.dnd);
    s.allowUrgent = _b(j['allowUrgent'], s.allowUrgent);
    s.greetMorning = _b(j['greetMorning'], s.greetMorning);
    s.greetEvening = _b(j['greetEvening'], s.greetEvening);
    s.morningAt = _i(j['morningAt'], s.morningAt);
    s.eveningAt = _i(j['eveningAt'], s.eveningAt);
    s.icebreakDays = _i(j['icebreakDays'], s.icebreakDays);
    s.stickerFreq = _d(j['stickerFreq'], s.stickerFreq);
    s.aiSaveSticker = _b(j['aiSaveSticker'], s.aiSaveSticker);
    s.stickerOnly = _b(j['stickerOnly'], s.stickerOnly);
    s.recall = _b(j['recall'], s.recall);
    s.recallPerHour = _i(j['recallPerHour'], s.recallPerHour);
    s.recallWindowSec = _i(j['recallWindowSec'], s.recallWindowSec);
    if (j['perms'] is Map) s.perms.addAll(Map<String, String>.from((j['perms'] as Map).map((k, v) => MapEntry('$k', '$v'))));
    if (j['mcp'] is List) s.mcp = [for (final e in j['mcp'] as List) Map<String, dynamic>.from(e as Map)];
    return s;
  }
}

/// Four honest starting points. Selecting one only writes the fields that
/// actually drive the engine; tool switches, MCP servers and quiet-hour times
/// survive untouched.
enum HumanPreset { natural, crisp, gentle, custom }

HumanPreset presetOf(HumanSettings s) {
  for (final preset in const [HumanPreset.natural, HumanPreset.crisp, HumanPreset.gentle]) {
    final v = _presetValues[preset]!;
    if (s.br == v.br &&
        s.pauseMode == v.pauseMode &&
        s.brDefaultMs == v.brDefaultMs &&
        s.replyDelayMs == v.replyDelayMs &&
        s.paceScale == v.paceScale &&
        s.randomRange == v.randomRange &&
        s.inboundDebounceMs == v.inboundDebounceMs &&
        s.proactive == v.proactive &&
        s.maxConsecutive == v.maxConsecutive &&
        s.stickerFreq == v.stickerFreq) {
      return preset;
    }
  }
  return HumanPreset.custom;
}

void applyPreset(HumanSettings s, HumanPreset preset) {
  final v = _presetValues[preset];
  if (v == null) return;
  s.br = v.br;
  s.pauseMode = v.pauseMode;
  s.brDefaultMs = v.brDefaultMs;
  s.replyDelayMs = v.replyDelayMs;
  s.paceScale = v.paceScale;
  s.randomRange = v.randomRange;
  s.inboundDebounceMs = v.inboundDebounceMs;
  s.proactive = v.proactive;
  s.maxConsecutive = v.maxConsecutive;
  s.stickerFreq = v.stickerFreq;
}

class _Preset {
  const _Preset({
    required this.br,
    required this.pauseMode,
    required this.brDefaultMs,
    required this.replyDelayMs,
    required this.paceScale,
    required this.randomRange,
    required this.inboundDebounceMs,
    required this.proactive,
    required this.maxConsecutive,
    required this.stickerFreq,
  });
  final bool br;
  final String pauseMode;
  final int brDefaultMs;
  final int replyDelayMs;
  final double paceScale;
  final double randomRange;
  final int inboundDebounceMs;
  final bool proactive;
  final int maxConsecutive;
  final double stickerFreq;
}

const _presetValues = <HumanPreset, _Preset>{
  HumanPreset.natural: _Preset(
    br: true,
    pauseMode: 'byLength',
    brDefaultMs: 600,
    replyDelayMs: 1500,
    paceScale: 1,
    randomRange: 0.2,
    inboundDebounceMs: 1500,
    proactive: true,
    maxConsecutive: 3,
    stickerFreq: 0.35,
  ),
  HumanPreset.crisp: _Preset(
    br: true,
    pauseMode: 'byLength',
    brDefaultMs: 320,
    replyDelayMs: 700,
    paceScale: 0.8,
    randomRange: 0.12,
    inboundDebounceMs: 0,
    proactive: true,
    maxConsecutive: 3,
    stickerFreq: 0.2,
  ),
  HumanPreset.gentle: _Preset(
    br: true,
    pauseMode: 'byLength',
    brDefaultMs: 900,
    replyDelayMs: 2600,
    paceScale: 1.3,
    randomRange: 0.25,
    inboundDebounceMs: 2500,
    proactive: true,
    maxConsecutive: 2,
    stickerFreq: 0.25,
  ),
};

/// All dice go through here. With a fixed seed the sequence depends on the chat
/// and on how many turns it has seen, so the same conversation replays alike.
class HumanRandom {
  HumanRandom(this._r);

  factory HumanRandom.forTurn(HumanSettings s, String chatId, int turn) {
    final seed = s.seed;
    return HumanRandom(seed == null ? Random() : Random(seed ^ chatId.hashCode ^ (turn * 7919)));
  }

  final Random _r;

  /// the underlying dice, for helpers that take a Random
  Random get raw => _r;

  double next() => _r.nextDouble();
  bool chance(double p) => _r.nextDouble() < p;

  /// base +- range, e.g. 600ms with 0.2 lands in 480..720
  int jitter(int base, double range) {
    if (base <= 0) return 0;
    final f = 1 + (_r.nextDouble() * 2 - 1) * range;
    return max(0, (base * f).round());
  }
}

// ------------------------------------------------------------------ status

enum StatusKind { online, away, dnd, typing, readNoReply }

String statusWire(StatusKind k) => switch (k) { StatusKind.readNoReply => 'read_no_reply', _ => k.name };

StatusKind statusFrom(String? raw) => switch (raw) {
      'away' => StatusKind.away,
      'dnd' => StatusKind.dnd,
      'typing' => StatusKind.typing,
      'read_no_reply' => StatusKind.readNoReply,
      _ => StatusKind.online,
    };

enum Stage { stranger, acquaintance, close }

enum StageMode { personaOnly, milestone }

// ------------------------------------------------------------------- state

/// Everything that makes the assistant feel like it lives between messages.
/// One per chat, saved with the chat.
class HumanState {
  HumanState();

  StatusKind status = StatusKind.online;
  Stage stage = Stage.stranger;

  int userMsgs = 0;
  int aiMsgs = 0;

  /// total minutes of back and forth, a gap over ten minutes does not count
  int interactionMin = 0;
  int firstAt = 0;
  int lastUserAt = 0;
  int lastAiAt = 0;
  int lastTickAt = 0;
  int lastReadAt = 0;

  /// Urgent speaks used in the current clingy quiet stretch, and when that
  /// stretch started. The counter is per quiet window, not per user reply.
  int clingyUrgentStamp = 0;
  int clingyUrgentCount = 0;
  int consecutiveProactive = 0;
  int turn = 0;
  final List<int> recallStamps = [];

  /// The character sheet as it was stored before the world book existed.
  ///
  /// Read once by the migration at startup (see data/world_book), which
  /// turns it into world books bound to the persona and clears this field.
  /// Nothing else may touch it: it is never injected and, with the card
  /// empty, [toJson] drops the key, so a migrated chat sheds the legacy
  /// block on its next save.
  Map<String, dynamic>? legacyCard;

  /// day keys ('yyyy-mm-dd:morning') of the greetings that were already queued
  final Set<String> autoKeys = {};

  /// What the header shows. A do not disturb switch
  /// outranks what the assistant last set itself.
  StatusKind effective(int now, {bool dnd = false}) {
    if (status == StatusKind.typing) return StatusKind.typing;
    if (dnd) return StatusKind.dnd;
    return status;
  }

  /// Counts interaction only. No sentiment regex runs here: the model reads
  /// the actual message, and the relationship stage is a discrete milestone,
  /// not a floating score.
  void noteUser(String text, int now) {
    if (firstAt == 0) firstAt = now;
    if (lastUserAt != 0 && now - lastUserAt < 10 * 60 * 1000) interactionMin += max(1, (now - lastUserAt) ~/ 60000);
    userMsgs++;
    lastUserAt = now;
    consecutiveProactive = 0;
    if (status == StatusKind.readNoReply || status == StatusKind.typing) status = StatusKind.online;
  }

  void noteAi(int now, {bool proactive = false}) {
    aiMsgs++;
    lastAiAt = now;
    if (proactive) consecutiveProactive++;
  }

  void tick(int now, {StageMode mode = StageMode.personaOnly}) {
    lastTickAt = now;
    if (mode == StageMode.milestone) evaluateStage(now);
  }

  /// Monotonic interaction milestones. It never runs in personaOnly mode, so
  /// the character card owns the relationship style by default.
  bool evaluateStage(int now) {
    final before = stage;
    switch (stage) {
      case Stage.stranger:
        if (userMsgs >= 20) stage = Stage.acquaintance;
      case Stage.acquaintance:
        if (userMsgs >= 100 && interactionMin >= 240) stage = Stage.close;
      case Stage.close:
        break;
    }
    return before != stage;
  }

  int recallsInLastHour(int now) => recallStamps.where((t) => now - t < 3600000).length;

  /// how long the chat has been quiet, from the later of the two sides
  int silence(int now) => now - max(lastUserAt, lastAiAt);

  Map<String, dynamic> toJson() => {
        'status': statusWire(status == StatusKind.typing ? StatusKind.online : status),
        'stage': stage.name,
        'userMsgs': userMsgs,
        'aiMsgs': aiMsgs,
        'interactionMin': interactionMin,
        'firstAt': firstAt,
        'lastUserAt': lastUserAt,
        'lastAiAt': lastAiAt,
        'lastTickAt': lastTickAt,
        'lastReadAt': lastReadAt,
        if (clingyUrgentStamp > 0) 'clingyUrgentStamp': clingyUrgentStamp,
        if (clingyUrgentCount > 0) 'clingyUrgentCount': clingyUrgentCount,
        'consecutiveProactive': consecutiveProactive,
        'turn': turn,
        'recallStamps': recallStamps,
        if (legacyCard != null) 'card': legacyCard,
        'autoKeys': autoKeys.toList(),
      };

  factory HumanState.fromJson(Map<String, dynamic> j) {
    final s = HumanState();
    s.status = statusFrom(j['status'] as String?);
    s.stage = _enum(Stage.values, j['stage'], Stage.stranger);
    s.userMsgs = _i(j['userMsgs'], 0);
    s.aiMsgs = _i(j['aiMsgs'], 0);
    s.interactionMin = _i(j['interactionMin'], 0);
    s.firstAt = _i(j['firstAt'], 0);
    s.lastUserAt = _i(j['lastUserAt'], 0);
    s.lastAiAt = _i(j['lastAiAt'], 0);
    s.lastTickAt = _i(j['lastTickAt'], 0);
    s.lastReadAt = _i(j['lastReadAt'], 0);
    s.clingyUrgentStamp = _i(j['clingyUrgentStamp'], 0);
    s.clingyUrgentCount = _i(j['clingyUrgentCount'], 0);
    s.consecutiveProactive = _i(j['consecutiveProactive'], 0);
    s.turn = _i(j['turn'], 0);
    s.recallStamps.addAll([for (final e in (j['recallStamps'] as List? ?? const [])) (e as num).toInt()]);
    // kept only for the startup migration, which moves it into a world book
    if (j['card'] is Map) s.legacyCard = Map<String, dynamic>.from(j['card'] as Map);
    s.autoKeys.addAll([for (final e in (j['autoKeys'] as List? ?? const [])) '$e']);
    return s;
  }
}

import 'dart:math';

double _d(Object? v, double f) => (v as num?)?.toDouble() ?? f;
int _i(Object? v, int f) => (v as num?)?.toInt() ?? f;
bool _b(Object? v, bool f) => v as bool? ?? f;
String _s(Object? v, String f) => v as String? ?? f;

/// Settings for the humanized presentation, memory, sticker, and proactive layer.
///
/// Global tool permissions and MCP servers live in `ToolCenter`, not here.
class HumanSettings {
  HumanSettings();

  // Master switches
  bool enabled = true;

  /// Companion tool sub-switch. Keeping [enabled] on with [toolsEnabled] off
  /// gives a true zero-tool companion mode.
  bool toolsEnabled = true;

  /// Pure gesture transfer/red-packet card in `send_card` (no balance ledger).
  bool transferCards = true;

  // Bubble splitting & pacing
  bool splitBubbles = true;

  /// `byLength` estimates inter-bubble pause from text length; `fixed` uses [pauseBaseMs].
  String pauseMode = 'byLength';
  int pauseBaseMs = 600;

  /// Read time before the first bubble of a reply.
  int replyDelayMs = 1500;

  /// Global multiplier on inter-bubble pause.
  double paceScale = 1.0;

  /// Timing randomness (±ratio).
  double jitter = 0.2;

  /// 0 normal, 1 loose (fewer full stops), 2 minimal.
  int punct = 0;

  /// Collect rapid-fire user messages before sending one request. 0 disables.
  int inboundDebounceMs = 1500;

  // Proactive messages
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

  // Stickers
  double stickerFreq = 0.35;
  bool aiSaveSticker = true;
  bool stickerOnly = true;

  // Recall
  bool recall = true;
  int recallPerHour = 4;
  int recallWindowSec = 180;

  bool inQuietHours(int nowMs) {
    if (!quiet) return false;
    final d = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final m = d.hour * 60 + d.minute;
    if (quietStart == quietEnd) return false;
    return quietStart < quietEnd
        ? (m >= quietStart && m < quietEnd)
        : (m >= quietStart || m < quietEnd);
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'toolsEnabled': toolsEnabled,
        'transferCards': transferCards,
        'splitBubbles': splitBubbles,
        'pauseMode': pauseMode,
        'pauseBaseMs': pauseBaseMs,
        'replyDelayMs': replyDelayMs,
        'paceScale': paceScale,
        'jitter': jitter,
        'punct': punct,
        'inboundDebounceMs': inboundDebounceMs,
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
      };

  factory HumanSettings.fromJson(Map<String, dynamic> j) {
    final s = HumanSettings();
    s.enabled = _b(j['enabled'], s.enabled);
    s.toolsEnabled = _b(j['toolsEnabled'], s.toolsEnabled);
    s.transferCards = _b(j['transferCards'], s.transferCards);
    s.splitBubbles = _b(j['splitBubbles'], _b(j['br'], s.splitBubbles));
    final mode = _s(j['pauseMode'], s.pauseMode);
    s.pauseMode =
        mode == 'fixed' || mode == 'byLength' ? mode : 'byLength';
    s.pauseBaseMs = _i(j['pauseBaseMs'], _i(j['brDefaultMs'], s.pauseBaseMs));
    s.replyDelayMs = _i(j['replyDelayMs'], s.replyDelayMs);
    s.paceScale = _d(j['paceScale'], s.paceScale);
    s.jitter = _d(j['jitter'], _d(j['randomRange'], s.jitter));
    s.punct = _i(j['punct'], s.punct).clamp(0, 2);
    s.inboundDebounceMs =
        _i(j['inboundDebounceMs'], s.inboundDebounceMs).clamp(0, 4000);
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
    return s;
  }
}

/// Four feel presets; applying one only updates pacing & proactivity feel.
enum HumanPreset { natural, crisp, gentle, custom }

HumanPreset presetOf(HumanSettings s) {
  for (final preset in const [
    HumanPreset.natural,
    HumanPreset.crisp,
    HumanPreset.gentle,
  ]) {
    final v = _presetValues[preset]!;
    if (s.splitBubbles == v.splitBubbles &&
        s.pauseMode == v.pauseMode &&
        s.pauseBaseMs == v.pauseBaseMs &&
        s.replyDelayMs == v.replyDelayMs &&
        s.paceScale == v.paceScale &&
        s.jitter == v.jitter &&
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
  s.splitBubbles = v.splitBubbles;
  s.pauseMode = v.pauseMode;
  s.pauseBaseMs = v.pauseBaseMs;
  s.replyDelayMs = v.replyDelayMs;
  s.paceScale = v.paceScale;
  s.jitter = v.jitter;
  s.inboundDebounceMs = v.inboundDebounceMs;
  s.proactive = v.proactive;
  s.maxConsecutive = v.maxConsecutive;
  s.stickerFreq = v.stickerFreq;
}

class _Preset {
  const _Preset({
    required this.splitBubbles,
    required this.pauseMode,
    required this.pauseBaseMs,
    required this.replyDelayMs,
    required this.paceScale,
    required this.jitter,
    required this.inboundDebounceMs,
    required this.proactive,
    required this.maxConsecutive,
    required this.stickerFreq,
  });
  final bool splitBubbles;
  final String pauseMode;
  final int pauseBaseMs;
  final int replyDelayMs;
  final double paceScale;
  final double jitter;
  final int inboundDebounceMs;
  final bool proactive;
  final int maxConsecutive;
  final double stickerFreq;
}

const _presetValues = <HumanPreset, _Preset>{
  HumanPreset.natural: _Preset(
    splitBubbles: true,
    pauseMode: 'byLength',
    pauseBaseMs: 600,
    replyDelayMs: 1500,
    paceScale: 1.0,
    jitter: 0.2,
    inboundDebounceMs: 1500,
    proactive: true,
    maxConsecutive: 3,
    stickerFreq: 0.35,
  ),
  HumanPreset.crisp: _Preset(
    splitBubbles: true,
    pauseMode: 'byLength',
    pauseBaseMs: 320,
    replyDelayMs: 700,
    paceScale: 0.8,
    jitter: 0.12,
    inboundDebounceMs: 0,
    proactive: true,
    maxConsecutive: 3,
    stickerFreq: 0.2,
  ),
  HumanPreset.gentle: _Preset(
    splitBubbles: true,
    pauseMode: 'byLength',
    pauseBaseMs: 900,
    replyDelayMs: 2600,
    paceScale: 1.3,
    jitter: 0.25,
    inboundDebounceMs: 2500,
    proactive: true,
    maxConsecutive: 2,
    stickerFreq: 0.25,
  ),
};

/// Lightweight timing randomness wrapper.
class HumanRandom {
  HumanRandom([Random? r]) : _r = r ?? Random();

  final Random _r;

  Random get raw => _r;

  double next() => _r.nextDouble();

  int jitter(int base, double range) {
    if (base <= 0) return 0;
    final f = 1 + (_r.nextDouble() * 2 - 1) * range;
    return max(0, (base * f).round());
  }
}

// ------------------------------------------------------------------ status

enum StatusKind { online, away, dnd, typing, readNoReply }

String statusWire(StatusKind k) => switch (k) {
      StatusKind.readNoReply => 'read_no_reply',
      _ => k.name,
    };

StatusKind statusFrom(String? raw) => switch (raw) {
      'away' => StatusKind.away,
      'dnd' => StatusKind.dnd,
      'typing' => StatusKind.typing,
      'read_no_reply' => StatusKind.readNoReply,
      _ => StatusKind.online,
    };

// ------------------------------------------------------------------- state

/// Per-chat live presence & interaction counters.
class HumanState {
  HumanState();

  StatusKind status = StatusKind.online;
  int userMsgs = 0;
  int aiMsgs = 0;
  int interactionMin = 0;
  int firstAt = 0;
  int lastUserAt = 0;
  int lastAiAt = 0;
  int lastReadAt = 0;
  int consecutiveProactive = 0;
  final List<int> recallStamps = [];

  /// Read-once legacy card migration payload (dropped once migrated to WorldBook).
  Map<String, dynamic>? legacyCard;

  /// Day keys (`yyyy-m-d:morning`) of auto-scheduled greetings already created.
  final Set<String> autoKeys = {};

  StatusKind effective(int now, {bool dnd = false}) {
    if (status == StatusKind.typing) return StatusKind.typing;
    if (dnd) return StatusKind.dnd;
    return status;
  }

  void noteUser(int now) {
    if (firstAt == 0) firstAt = now;
    if (lastUserAt != 0 && now - lastUserAt < 10 * 60 * 1000) {
      interactionMin += max(1, (now - lastUserAt) ~/ 60000);
    }
    userMsgs++;
    lastUserAt = now;
    consecutiveProactive = 0;
    if (status == StatusKind.readNoReply || status == StatusKind.typing) {
      status = StatusKind.online;
    }
  }

  void noteAi(int now, {bool proactive = false}) {
    aiMsgs++;
    lastAiAt = now;
    if (proactive) consecutiveProactive++;
  }

  int recallsInLastHour(int now) =>
      recallStamps.where((t) => now - t < 3600000).length;

  int silence(int now) => now - max(lastUserAt, lastAiAt);

  Map<String, dynamic> toJson() => {
        'status': statusWire(
            status == StatusKind.typing ? StatusKind.online : status),
        'userMsgs': userMsgs,
        'aiMsgs': aiMsgs,
        'interactionMin': interactionMin,
        'firstAt': firstAt,
        'lastUserAt': lastUserAt,
        'lastAiAt': lastAiAt,
        'lastReadAt': lastReadAt,
        'consecutiveProactive': consecutiveProactive,
        'recallStamps': recallStamps,
        if (legacyCard != null) 'card': legacyCard,
        'autoKeys': autoKeys.toList(),
      };

  factory HumanState.fromJson(Map<String, dynamic> j) {
    final s = HumanState();
    s.status = statusFrom(j['status'] as String?);
    s.userMsgs = _i(j['userMsgs'], 0);
    s.aiMsgs = _i(j['aiMsgs'], 0);
    s.interactionMin = _i(j['interactionMin'], 0);
    s.firstAt = _i(j['firstAt'], 0);
    s.lastUserAt = _i(j['lastUserAt'], 0);
    s.lastAiAt = _i(j['lastAiAt'], 0);
    s.lastReadAt = _i(j['lastReadAt'], 0);
    s.consecutiveProactive = _i(j['consecutiveProactive'], 0);
    s.recallStamps.addAll([
      for (final e in (j['recallStamps'] as List? ?? const [])) (e as num).toInt()
    ]);
    if (j['card'] is Map) {
      s.legacyCard = Map<String, dynamic>.from(j['card'] as Map);
    }
    s.autoKeys.addAll([
      for (final e in (j['autoKeys'] as List? ?? const [])) '$e'
    ]);
    return s;
  }
}

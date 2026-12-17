import 'schema.dart' show ReasoningEffort;

/// Both stored bubbles and assembled history can locate the same checkpoint.
abstract interface class MessageAnchor {
  String get id;
  int get time;
}

/// Persisted compaction checkpoint for one conversation.
class Compaction {
  const Compaction({
    required this.summary,
    required this.upToMessageId,
    required this.reasoningDigest,
    required this.createdAt,
    this.upToTimestamp = 0,
  });

  final String summary;
  final String upToMessageId;
  final String reasoningDigest;
  final int createdAt;

  /// Epoch ms of the [upToMessageId] message. Used as a fallback cut boundary
  /// when the anchor message is later deleted so summarized history is never
  /// re-sent alongside [summary].
  final int upToTimestamp;

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'upToMessageId': upToMessageId,
        'reasoningDigest': reasoningDigest,
        'createdAt': createdAt,
        if (upToTimestamp > 0) 'upToTimestamp': upToTimestamp,
      };

  static Compaction fromJson(Map<String, dynamic> j) => Compaction(
        summary: j['summary'] as String? ?? '',
        upToMessageId: j['upToMessageId'] as String? ?? '',
        reasoningDigest: j['reasoningDigest'] as String? ?? '',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        upToTimestamp: (j['upToTimestamp'] as num?)?.toInt() ?? 0,
      );
}

/// Global settings for automatic conversation history compaction.
class CompactionSettings {
  const CompactionSettings({
    this.enabled = true,
    this.dailyEnabled = true,
    this.providerId = '',
    this.modelId = '',
    this.targetChars = 1200,
    this.triggerRatio = 0.70,
    this.reasoning = ReasoningEffort.off,
  });

  final bool enabled;
  final bool dailyEnabled;
  final String providerId;
  final String modelId;
  final int targetChars;
  final double triggerRatio;
  final ReasoningEffort reasoning;

  CompactionSettings copyWith({
    bool? enabled,
    bool? dailyEnabled,
    String? providerId,
    String? modelId,
    int? targetChars,
    double? triggerRatio,
    ReasoningEffort? reasoning,
  }) =>
      CompactionSettings(
        enabled: enabled ?? this.enabled,
        dailyEnabled: dailyEnabled ?? this.dailyEnabled,
        providerId: providerId ?? this.providerId,
        modelId: modelId ?? this.modelId,
        targetChars: targetChars ?? this.targetChars,
        triggerRatio: triggerRatio ?? this.triggerRatio,
        reasoning: reasoning ?? this.reasoning,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'dailyEnabled': dailyEnabled,
        'providerId': providerId,
        'modelId': modelId,
        'targetChars': targetChars,
        'triggerRatio': triggerRatio,
        'reasoning': reasoning.name,
      };

  static CompactionSettings fromJson(Object? raw) {
    if (raw is! Map) return const CompactionSettings();
    final j = raw.cast<String, dynamic>();
    return CompactionSettings(
      enabled: j['enabled'] as bool? ?? true,
      dailyEnabled: j['dailyEnabled'] as bool? ?? true,
      providerId: j['providerId'] as String? ?? '',
      modelId: j['modelId'] as String? ?? '',
      targetChars: ((j['targetChars'] as num?)?.toInt() ?? 1200).clamp(200, 8000),
      triggerRatio: ((j['triggerRatio'] as num?)?.toDouble() ?? 0.70).clamp(0.10, 0.90),
      reasoning: ReasoningEffort.values
              .where((v) => v.name == j['reasoning'])
              .firstOrNull ??
          ReasoningEffort.off,
    );
  }
}

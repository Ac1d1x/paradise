/// Persisted compaction checkpoint for one conversation.
class Compaction {
  const Compaction({
    required this.summary,
    required this.upToMessageId,
    required this.reasoningDigest,
    required this.createdAt,
  });

  final String summary;
  final String upToMessageId;
  final String reasoningDigest;
  final int createdAt;

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'upToMessageId': upToMessageId,
        'reasoningDigest': reasoningDigest,
        'createdAt': createdAt,
      };

  static Compaction fromJson(Map<String, dynamic> j) => Compaction(
        summary: j['summary'] as String? ?? '',
        upToMessageId: j['upToMessageId'] as String? ?? '',
        reasoningDigest: j['reasoningDigest'] as String? ?? '',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );
}

/// Global settings for automatic conversation history compaction.
class CompactionSettings {
  const CompactionSettings({
    this.enabled = true,
    this.providerId = '',
    this.modelId = '',
    this.targetChars = 1200,
    this.triggerRatio = 0.75,
  });

  final bool enabled;
  final String providerId;
  final String modelId;
  final int targetChars;
  final double triggerRatio;

  CompactionSettings copyWith({
    bool? enabled,
    String? providerId,
    String? modelId,
    int? targetChars,
    double? triggerRatio,
  }) =>
      CompactionSettings(
        enabled: enabled ?? this.enabled,
        providerId: providerId ?? this.providerId,
        modelId: modelId ?? this.modelId,
        targetChars: targetChars ?? this.targetChars,
        triggerRatio: triggerRatio ?? this.triggerRatio,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'providerId': providerId,
        'modelId': modelId,
        'targetChars': targetChars,
        'triggerRatio': triggerRatio,
      };

  static CompactionSettings fromJson(Object? raw) {
    if (raw is! Map) return const CompactionSettings();
    final j = raw.cast<String, dynamic>();
    return CompactionSettings(
      enabled: j['enabled'] as bool? ?? true,
      providerId: j['providerId'] as String? ?? '',
      modelId: j['modelId'] as String? ?? '',
      targetChars: ((j['targetChars'] as num?)?.toInt() ?? 1200).clamp(200, 8000),
      triggerRatio: ((j['triggerRatio'] as num?)?.toDouble() ?? 0.75).clamp(0.3, 0.95),
    );
  }
}

/// Default and upper ceiling for historical images sent alongside a request.
const int defaultHistoryImages = 3;
const int maxHistoryImages = 12;

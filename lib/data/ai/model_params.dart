enum ReasoningEffort { auto, off, low, medium, high }

class ModelParams {
  const ModelParams(
      {this.temperature,
      this.maxOutput,
      this.topP,
      this.reasoning = ReasoningEffort.auto});

  static const none = ModelParams();
  static const _unchanged = Object();

  final double? temperature;
  final int? maxOutput;
  final double? topP;
  final ReasoningEffort reasoning;

  ModelParams copyWith({
    Object? temperature = _unchanged,
    Object? maxOutput = _unchanged,
    Object? topP = _unchanged,
    ReasoningEffort? reasoning,
  }) =>
      ModelParams(
        temperature: identical(temperature, _unchanged)
            ? this.temperature
            : (temperature as num?)?.toDouble(),
        maxOutput: identical(maxOutput, _unchanged)
            ? this.maxOutput
            : maxOutput as int?,
        topP: identical(topP, _unchanged)
            ? this.topP
            : (topP as num?)?.toDouble(),
        reasoning: reasoning ?? this.reasoning,
      );

  Map<String, dynamic> toJson() => {
        if (temperature != null) 'temperature': temperature,
        if (maxOutput != null) 'maxOutput': maxOutput,
        if (topP != null) 'topP': topP,
        'reasoning': reasoning.name,
      };

  static ModelParams fromJson(Object? raw) {
    if (raw is! Map) return none;
    return ModelParams(
      temperature: _finite(raw['temperature'])?.clamp(0, 2).toDouble(),
      maxOutput: _finite(raw['maxOutput'])?.clamp(0, 2147483647).toInt(),
      topP: _finite(raw['topP'])?.clamp(0, 1).toDouble(),
      reasoning: ReasoningEffort.values
              .where((effort) => effort.name == raw['reasoning'])
              .firstOrNull ??
          ReasoningEffort.auto,
    );
  }
}

class NetPolicy {
  const NetPolicy(
      {this.connectMs = 20000,
      this.firstEventMs = 45000,
      this.idleMs = 60000,
      this.totalMs = 0});

  const NetPolicy.override(
      {this.connectMs = 0,
      this.firstEventMs = 0,
      this.idleMs = 0,
      this.totalMs = 0});

  final int connectMs;
  final int firstEventMs;
  final int idleMs;
  final int totalMs;

  NetPolicy merge(NetPolicy? override) => override == null
      ? this
      : NetPolicy(
          connectMs: override.connectMs > 0 ? override.connectMs : connectMs,
          firstEventMs:
              override.firstEventMs > 0 ? override.firstEventMs : firstEventMs,
          idleMs: override.idleMs > 0 ? override.idleMs : idleMs,
          totalMs: override.totalMs > 0 ? override.totalMs : totalMs,
        );

  Map<String, dynamic> toJson() => {
        'connectMs': connectMs,
        'firstEventMs': firstEventMs,
        'idleMs': idleMs,
        'totalMs': totalMs,
      };

  static NetPolicy fromJson(Object? raw, {bool partial = false}) {
    final defaults = partial ? const NetPolicy.override() : const NetPolicy();
    if (raw is! Map) return defaults;
    int duration(String field, int fallback, int min, int max) {
      final value = _finite(raw[field]);
      if (value == null) return fallback;
      if (value <= 0 && (partial || field == 'totalMs')) return 0;
      return value.clamp(min, max).toInt();
    }

    return NetPolicy(
      connectMs: duration('connectMs', defaults.connectMs, 5000, 120000),
      firstEventMs:
          duration('firstEventMs', defaults.firstEventMs, 10000, 600000),
      idleMs: duration('idleMs', defaults.idleMs, 10000, 600000),
      totalMs: duration('totalMs', defaults.totalMs, 30000, 3600000),
    );
  }
}

num? _finite(Object? value) => value is num && value.isFinite ? value : null;

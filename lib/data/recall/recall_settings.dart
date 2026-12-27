import '../models.dart';
import 'recall_models.dart';

class RecallSettings {
  const RecallSettings({
    this.enabled = true,
    this.defaultAccess = MemoryAccess.full,
    this.topK = 4,
    this.budgetChars = 1600,
    this.minScore = 0,
    this.triggerBoost = 3,
    this.minQueryChars = 3,
    this.absorbWorldLore = true,
    this.autoDistillOnCompact = true,
    this.distillBatchLimit = 40,
    this.roleAtomCap = 5000,
    this.globalAtomCap = 5000,
    this.topicAtomCap = 100,
    this.retrievalMode = RecallRetrievalMode.lexical,
    this.minCosine = 0.55,
    this.vectorWeight = 0.4,
    this.idleUnloadMinutes = 12,
    this.innerMonologueEnabled = true,
  });

  final bool enabled;
  final MemoryAccess defaultAccess;
  final int topK;
  final int budgetChars;
  final double minScore;
  final double triggerBoost;
  final int minQueryChars;
  final bool absorbWorldLore;
  final bool autoDistillOnCompact;
  final int distillBatchLimit;
  final int roleAtomCap;
  final int globalAtomCap;
  final int topicAtomCap;
  final RecallRetrievalMode retrievalMode;
  final double minCosine;
  final double vectorWeight;
  final int idleUnloadMinutes;
  final bool innerMonologueEnabled;

  bool get hybridEnabled => retrievalMode == RecallRetrievalMode.hybrid;

  bool get absorbsLore => enabled && absorbWorldLore;
  bool get autoDistill => enabled && autoDistillOnCompact;
  int atomCap(String scope) =>
      scope == globalRecallScope ? globalAtomCap : roleAtomCap;

  RecallSettings copyWith({
    bool? enabled,
    MemoryAccess? defaultAccess,
    int? topK,
    int? budgetChars,
    double? minScore,
    double? triggerBoost,
    int? minQueryChars,
    bool? absorbWorldLore,
    bool? autoDistillOnCompact,
    int? distillBatchLimit,
    int? roleAtomCap,
    int? globalAtomCap,
    int? topicAtomCap,
    RecallRetrievalMode? retrievalMode,
    double? minCosine,
    double? vectorWeight,
    int? idleUnloadMinutes,
    bool? innerMonologueEnabled,
  }) =>
      RecallSettings(
        enabled: enabled ?? this.enabled,
        defaultAccess: defaultAccess ?? this.defaultAccess,
        topK: (topK ?? this.topK).clamp(1, 8),
        budgetChars: (budgetChars ?? this.budgetChars).clamp(400, 6000),
        minScore: (minScore ?? this.minScore).clamp(0.0, 100.0),
        triggerBoost: (triggerBoost ?? this.triggerBoost).clamp(1.0, 10.0),
        minQueryChars: (minQueryChars ?? this.minQueryChars).clamp(0, 100),
        absorbWorldLore: absorbWorldLore ?? this.absorbWorldLore,
        autoDistillOnCompact: autoDistillOnCompact ?? this.autoDistillOnCompact,
        distillBatchLimit:
            (distillBatchLimit ?? this.distillBatchLimit).clamp(20, 80),
        roleAtomCap: (roleAtomCap ?? this.roleAtomCap).clamp(1, 100000),
        globalAtomCap: (globalAtomCap ?? this.globalAtomCap).clamp(1, 100000),
        topicAtomCap: (topicAtomCap ?? this.topicAtomCap).clamp(20, 500),
        retrievalMode: retrievalMode ?? this.retrievalMode,
        minCosine: (minCosine ?? this.minCosine).clamp(0.55, 0.85),
        vectorWeight: (vectorWeight ?? this.vectorWeight).clamp(0.1, 0.8),
        idleUnloadMinutes:
            (idleUnloadMinutes ?? this.idleUnloadMinutes).clamp(1, 60),
        innerMonologueEnabled:
            innerMonologueEnabled ?? this.innerMonologueEnabled,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'defaultAccess': defaultAccess.name,
        'topK': topK,
        'budgetChars': budgetChars,
        'minScore': minScore,
        'triggerBoost': triggerBoost,
        'minQueryChars': minQueryChars,
        'absorbWorldLore': absorbWorldLore,
        'autoDistillOnCompact': autoDistillOnCompact,
        'distillBatchLimit': distillBatchLimit,
        'roleAtomCap': roleAtomCap,
        'globalAtomCap': globalAtomCap,
        'topicAtomCap': topicAtomCap,
        'retrievalMode': retrievalMode.name,
        'minCosine': minCosine,
        'vectorWeight': vectorWeight,
        'idleUnloadMinutes': idleUnloadMinutes,
        'innerMonologueEnabled': innerMonologueEnabled,
      };

  factory RecallSettings.fromJson(Map<String, dynamic> json) {
    final access = json['defaultAccess'] as String?;
    return const RecallSettings().copyWith(
      enabled: json['enabled'] as bool?,
      defaultAccess: access == null ? null : MemoryAccess.values.byName(access),
      topK: json['topK'] as int?,
      budgetChars: json['budgetChars'] as int?,
      minScore: (json['minScore'] as num?)?.toDouble(),
      triggerBoost: (json['triggerBoost'] as num?)?.toDouble(),
      minQueryChars: json['minQueryChars'] as int?,
      absorbWorldLore: json['absorbWorldLore'] as bool?,
      autoDistillOnCompact: json['autoDistillOnCompact'] as bool?,
      distillBatchLimit: json['distillBatchLimit'] as int?,
      roleAtomCap: json['roleAtomCap'] as int?,
      globalAtomCap: json['globalAtomCap'] as int?,
      topicAtomCap: json['topicAtomCap'] as int?,
      retrievalMode: RecallRetrievalMode.values.firstWhere(
        (mode) => mode.name == json['retrievalMode'],
        orElse: () => RecallRetrievalMode.lexical,
      ),
      minCosine: (json['minCosine'] as num?)?.toDouble(),
      vectorWeight: (json['vectorWeight'] as num?)?.toDouble(),
      idleUnloadMinutes: json['idleUnloadMinutes'] as int?,
      innerMonologueEnabled: json['innerMonologueEnabled'] as bool?,
    );
  }
}

enum RecallRetrievalMode { lexical, hybrid }

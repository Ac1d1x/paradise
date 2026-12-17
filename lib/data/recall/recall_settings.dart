import '../models.dart';
import 'recall_models.dart';

class RecallSettings {
  const RecallSettings({
    this.enabled = true,
    this.defaultAccess = MemoryAccess.full,
    this.topK = 4,
    this.budgetChars = 1000,
    this.minScore = 0,
    this.triggerBoost = 3,
    this.minQueryChars = 3,
    this.absorbWorldLore = true,
    this.autoDistillOnCompact = true,
    this.distillBatchLimit = 40,
    this.roleAtomCap = 150,
    this.globalAtomCap = 200,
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
  }) =>
      RecallSettings(
        enabled: enabled ?? this.enabled,
        defaultAccess: defaultAccess ?? this.defaultAccess,
        topK: (topK ?? this.topK).clamp(1, 8),
        budgetChars: (budgetChars ?? this.budgetChars).clamp(400, 4000),
        minScore: (minScore ?? this.minScore).clamp(0.0, 100.0),
        triggerBoost: (triggerBoost ?? this.triggerBoost).clamp(1.0, 10.0),
        minQueryChars: (minQueryChars ?? this.minQueryChars).clamp(0, 100),
        absorbWorldLore: absorbWorldLore ?? this.absorbWorldLore,
        autoDistillOnCompact: autoDistillOnCompact ?? this.autoDistillOnCompact,
        distillBatchLimit:
            (distillBatchLimit ?? this.distillBatchLimit).clamp(20, 80),
        roleAtomCap: (roleAtomCap ?? this.roleAtomCap).clamp(1, 1000),
        globalAtomCap: (globalAtomCap ?? this.globalAtomCap).clamp(1, 1000),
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
    );
  }
}

/// Per-goal risk appetite for the advisor harness.
enum RiskTolerance { conservative, moderate, aggressive }

/// User-defined portfolio goal (targets + risk). Editable; no hardcoded presets.
class Goal {
  const Goal({
    this.id,
    required this.goalText,
    required this.targetAssetSymbol,
    required this.targetValueUsd,
    this.deadlineDate,
    this.riskTolerance = RiskTolerance.moderate,
    this.archived = false,
  });

  final int? id;
  final String goalText;
  final String targetAssetSymbol;
  final double targetValueUsd;
  final DateTime? deadlineDate;
  final RiskTolerance riskTolerance;
  final bool archived;

  Goal copyWith({
    int? id,
    String? goalText,
    String? targetAssetSymbol,
    double? targetValueUsd,
    DateTime? deadlineDate,
    bool clearDeadline = false,
    RiskTolerance? riskTolerance,
    bool? archived,
  }) {
    return Goal(
      id: id ?? this.id,
      goalText: goalText ?? this.goalText,
      targetAssetSymbol: targetAssetSymbol ?? this.targetAssetSymbol,
      targetValueUsd: targetValueUsd ?? this.targetValueUsd,
      deadlineDate: clearDeadline ? null : (deadlineDate ?? this.deadlineDate),
      riskTolerance: riskTolerance ?? this.riskTolerance,
      archived: archived ?? this.archived,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        if (id != null) 'id': id,
        'goal_text': goalText,
        'target_asset_symbol': targetAssetSymbol.trim().toUpperCase(),
        'target_value_usd': targetValueUsd,
        'deadline_date': deadlineDate?.toUtc().toIso8601String(),
        'risk_tolerance': riskTolerance.name,
        'archived': archived ? 1 : 0,
      };

  static Goal fromMap(Map<String, Object?> row) {
    final rawRisk = '${row['risk_tolerance'] ?? 'moderate'}'.toLowerCase();
    final risk = RiskTolerance.values.firstWhere(
      (r) => r.name == rawRisk,
      orElse: () => RiskTolerance.moderate,
    );
    DateTime? deadline;
    final rawDeadline = row['deadline_date'];
    if (rawDeadline != null && '$rawDeadline'.trim().isNotEmpty) {
      deadline = DateTime.tryParse('$rawDeadline')?.toUtc();
    }
    return Goal(
      id: row['id'] is int ? row['id'] as int : int.tryParse('${row['id']}'),
      goalText: '${row['goal_text'] ?? ''}',
      targetAssetSymbol: '${row['target_asset_symbol'] ?? ''}'.toUpperCase(),
      targetValueUsd: (row['target_value_usd'] is num)
          ? (row['target_value_usd'] as num).toDouble()
          : double.tryParse('${row['target_value_usd']}') ?? 0,
      deadlineDate: deadline,
      riskTolerance: risk,
      archived: (row['archived'] is num)
          ? (row['archived'] as num).toInt() != 0
          : '${row['archived']}' == '1' || '${row['archived']}' == 'true',
    );
  }

  /// Snake_case JSON for advisor system prompt context.
  Map<String, dynamic> toContextJson() => <String, dynamic>{
        if (id != null) 'id': id,
        'goal_text': goalText,
        'target_asset_symbol': targetAssetSymbol,
        'target_value_usd': targetValueUsd,
        'deadline_date': deadlineDate?.toUtc().toIso8601String(),
        'risk_tolerance': riskTolerance.name,
      };
}

// GET /api/ride/goal 의 goal: 웹에서 설정한 진행 중인 FTP 훈련 목표 (없으면 null)
class TrainingGoal {
  const TrainingGoal({
    required this.focus,
    required this.targetDate,
    required this.targetFtp,
    this.startDate,
    this.startFtp,
    this.weeklyHours,
    this.startWeight,
    this.targetWeight,
    this.targetCadence,
    this.notes,
  });

  final String focus; // FTP · VO2 · ENDURANCE …
  final DateTime targetDate;
  final int targetFtp;
  final DateTime? startDate;
  final int? startFtp;
  final double? weeklyHours;
  final double? startWeight;
  final double? targetWeight;
  final int? targetCadence;
  final String? notes;

  static TrainingGoal? fromView(Map<String, dynamic> view) {
    final g = view['goal'];
    if (g is! Map<String, dynamic>) return null;
    final target = DateTime.tryParse(g['targetDate'] as String? ?? '');
    final ftp = (g['targetFtp'] as num?)?.toInt();
    if (target == null || ftp == null) return null;
    return TrainingGoal(
      focus: g['focus'] as String? ?? 'FTP',
      targetDate: target,
      targetFtp: ftp,
      startDate: DateTime.tryParse(g['startDate'] as String? ?? ''),
      startFtp: (g['startFtp'] as num?)?.toInt(),
      weeklyHours: (g['weeklyHours'] as num?)?.toDouble(),
      startWeight: (g['startWeight'] as num?)?.toDouble(),
      targetWeight: (g['targetWeight'] as num?)?.toDouble(),
      targetCadence: (g['targetCadence'] as num?)?.toInt(),
      notes: (g['notes'] as String?)?.trim(),
    );
  }

  // 화면 · 코칭 질문용 한 줄: "FTP 210→230W · 체중 84.5→78kg · 케이던스 90rpm · 주 6시간 · 2027-03-01 까지"
  String get summary {
    String n(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
    final d = targetDate;
    return [
      'FTP ${startFtp != null ? '$startFtp→' : ''}${targetFtp}W',
      if (targetWeight != null)
        '체중 ${startWeight != null ? '${n(startWeight!)}→' : ''}${n(targetWeight!)}kg',
      if (targetCadence != null) '케이던스 ${targetCadence}rpm',
      if (weeklyHours != null) '주 ${n(weeklyHours!)}시간',
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} 까지',
    ].join(' · ');
  }
}

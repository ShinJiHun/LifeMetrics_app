import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'rando_goal.dart';

// 랜도너 목표 탭에서 고른 값 (목표 거리 · 쉬는 시간 · 대회 시기). 폰에만 저장.
// 서버의 /api/ride/goal 은 웹의 FTP 훈련 목표라(목표 FTP 필수, 저장하면 기존 목표를 보관 처리) 따로 둔다
class RandoGoalPrefs {
  const RandoGoalPrefs({required this.goal, required this.restHours, this.event});

  final RandoGoal goal;
  final double restHours;
  final DateTime? event; // 대회 달 (1일)

  static const _key = 'rando_goal_prefs';

  RandoGoalPrefs copyWith({RandoGoal? goal, double? restHours, DateTime? event}) =>
      RandoGoalPrefs(
        goal: goal ?? this.goal,
        restHours: restHours ?? this.restHours,
        event: event ?? this.event,
      );

  // 저장된 게 없거나 읽을 수 없으면 null
  static Future<RandoGoalPrefs?> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final km = (j['distanceKm'] as num?)?.toInt();
      final goal = RandoGoal.values.where((g) => g.distanceKm == km).firstOrNull;
      if (goal == null) return null;
      final event = DateTime.tryParse(j['event'] as String? ?? '');
      return RandoGoalPrefs(
        goal: goal,
        restHours: ((j['restHours'] as num?)?.toDouble() ?? goal.defaultRestHours)
            .clamp(0.0, goal.limitHours * 0.4),
        event: event == null ? null : DateTime(event.year, event.month),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'distanceKm': goal.distanceKm,
        'restHours': restHours,
        if (event != null)
          'event':
              '${event!.year}-${event!.month.toString().padLeft(2, '0')}-01',
      }),
    );
  }
}

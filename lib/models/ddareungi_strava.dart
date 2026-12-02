// POST /api/ddareungi/strava/import 응답: Strava 에서 장비(Gear) 이름이 "따릉이"인 활동
class DdareungiStravaResult {
  const DdareungiStravaResult({
    this.gears = const [],
    this.scanned = 0,
    this.rides = const [],
    this.message,
  });

  final List<String> gears; // 찾은 따릉이 장비 이름
  final int scanned; // 확인한 Strava 활동 수
  final List<DdareungiStravaRide> rides; // 최신순
  final String? message; // 없을 때 · 서버 설정 문제 안내

  // 미리보기에서 새로 추가 · 캡처 기록 교체 예정인 건수
  int get newCount => rides.where((r) => r.status == 'preview').length;
  int get replaceCount => rides.where((r) => r.status == 'replace').length;
  int get savedCount =>
      rides.where((r) => r.status == 'saved' || r.status == 'replaced').length;

  factory DdareungiStravaResult.fromJson(Map<String, dynamic> json) =>
      DdareungiStravaResult(
        gears: [
          for (final g in json['gears'] as List? ?? const [])
            if (g is String) g,
        ],
        scanned: (json['scanned'] as num?)?.toInt() ?? 0,
        rides: [
          for (final r in json['rides'] as List? ?? const [])
            if (r is Map<String, dynamic>) DdareungiStravaRide.fromJson(r),
        ],
        message: json['message'] as String?,
      );
}

class DdareungiStravaRide {
  const DdareungiStravaRide({
    required this.status,
    required this.stravaId,
    this.activityId,
    this.name,
    this.rentStation,
    this.returnStation,
    this.startTime,
    this.endTime,
    this.distanceKm,
    this.durationMin,
    this.calories,
    this.caloriesEstimated = false,
    this.avgHeartRate,
    this.hasRoute = false,
    this.message,
  });

  // saved 추가함 / replaced 교체함 / duplicate 이미 있음 /
  // preview 추가 예정 / replace 캡처 기록 교체 예정 / fail 실패
  final String status;
  final int stravaId;
  final int? activityId; // 저장된 라이딩 id
  final String? name;
  final String? rentStation;
  final String? returnStation;
  final DateTime? startTime; // 현지 시각
  final DateTime? endTime;
  final double? distanceKm;
  final int? durationMin;
  final int? calories;
  final bool caloriesEstimated; // Strava 값이 없어 MET 로 추정
  final int? avgHeartRate;
  final bool hasRoute;
  final String? message;

  String get statusLabel => switch (status) {
    'saved' => '추가함',
    'replaced' => '교체함',
    'duplicate' => '이미 있음',
    'preview' => '추가 예정',
    'replace' => '캡처 기록 교체',
    'fail' => '실패',
    _ => status,
  };

  // 대여소 → 반납 대여소, 없으면 Strava 활동 이름
  String get title => rentStation != null && returnStation != null
      ? '$rentStation → $returnStation'
      : (name?.trim().isNotEmpty == true ? name!.trim() : '따릉이');

  factory DdareungiStravaRide.fromJson(Map<String, dynamic> json) =>
      DdareungiStravaRide(
        status: json['status'] as String? ?? 'fail',
        stravaId: (json['stravaId'] as num?)?.toInt() ?? 0,
        activityId: (json['activityId'] as num?)?.toInt(),
        name: json['name'] as String?,
        rentStation: json['rentStation'] as String?,
        returnStation: json['returnStation'] as String?,
        startTime: _time(json['startTime']),
        endTime: _time(json['endTime']),
        distanceKm: (json['distanceKm'] as num?)?.toDouble(),
        durationMin: (json['durationMin'] as num?)?.toInt(),
        calories: (json['calories'] as num?)?.toInt(),
        caloriesEstimated: json['caloriesSource'] == 'met',
        avgHeartRate: (json['avgHeartRate'] as num?)?.toInt(),
        hasRoute: json['hasRoute'] == true,
        message: json['message'] as String?,
      );
}

// 서버는 LocalDateTime 문자열(Z 없음)이나 Strava 원본(현지 시각에 Z)을 줌 → 벽시계 시각 그대로
DateTime? _time(Object? v) {
  if (v is! String || v.isEmpty) return null;
  final s = v.endsWith('Z') ? v.substring(0, v.length - 1) : v;
  return DateTime.tryParse(s);
}

// GET /api/power/profile: 파워미터 기록으로 서버가 만든 파워 커브 · 라이더 성향 · 존 분포 · 피로 저항
// (파워미터를 쓰기 시작한 날(meterSince) 이후 라이딩만, 체중은 최근 인바디 기준)
class PowerProfile {
  const PowerProfile({
    required this.meterSince,
    required this.rideCount,
    required this.totalHours,
    required this.totalKm,
    required this.weightKg,
    required this.ftpSetting,
    required this.ftpSettingEstimated,
    required this.estimatedFtp,
    required this.recentEstimatedFtp,
    required this.curve,
    required this.riderType,
    required this.zones,
    required this.durability,
  });

  final String meterSince; // yyyy-MM-dd
  final int rideCount;
  final double totalHours;
  final double totalKm;
  final double weightKg;
  final int ftpSetting; // 존 설정의 FTP (없으면 서버 추정값)
  final bool ftpSettingEstimated;
  final int estimatedFtp; // 최고 20분 × 0.95
  final int recentEstimatedFtp; // 최근 90일 최고 20분 × 0.95, 없으면 0
  final List<CurvePoint> curve; // 짧은 시간 → 긴 시간
  final RiderType riderType;
  final List<ZoneTime> zones; // Z1 ~ Z7
  final Durability durability;

  // 추정 FTP 의 W/kg: 최고 20분을 낸 날 체중 기준 (예전 서버처럼 그날 체중이 없으면 현재 체중)
  double get estimatedFtpWkg {
    final w = curve.where((c) => c.seconds == 1200).firstOrNull?.weightKg ?? weightKg;
    return w > 0 ? estimatedFtp / w : 0;
  }

  factory PowerProfile.fromJson(Map<String, dynamic> json) => PowerProfile(
    meterSince: json['meterSince'] as String? ?? '',
    rideCount: _int(json['rideCount']),
    totalHours: _double(json['totalHours']),
    totalKm: _double(json['totalKm']),
    weightKg: _double(json['weightKg']),
    ftpSetting: _int(json['ftpSetting']),
    ftpSettingEstimated: json['ftpSettingEstimated'] == true,
    estimatedFtp: _int(json['estimatedFtp']),
    recentEstimatedFtp: _int(json['recentEstimatedFtp']),
    curve: _list(json['curve'], CurvePoint.fromJson),
    riderType: RiderType.fromJson(
      json['riderType'] as Map<String, dynamic>? ?? const {},
    ),
    zones: _list(json['zones'], ZoneTime.fromJson),
    durability: Durability.fromJson(
      json['durability'] as Map<String, dynamic>? ?? const {},
    ),
  );
}

// 파워 커브 한 점: 그 시간 동안 낸 최고 평균 파워와 그걸 기록한 라이딩
class CurvePoint {
  const CurvePoint({
    required this.seconds,
    required this.label,
    required this.watts,
    required this.wkg,
    this.activityId,
    this.date,
    this.name,
    this.recentWatts = 0,
    this.weightKg,
  });

  final int seconds;
  final String label; // 5초, 1분, 20분 …
  final int watts;
  final double wkg;
  final int? activityId;
  final DateTime? date;
  final String? name;
  final int recentWatts; // 최근 90일 최고, 없으면 0
  final double? weightKg; // wkg 계산에 쓴 체중 (그 기록을 낸 날). 예전 서버는 안 줌

  factory CurvePoint.fromJson(Map<String, dynamic> json) => CurvePoint(
    seconds: _int(json['seconds']),
    label: json['label'] as String? ?? '',
    watts: _int(json['watts']),
    wkg: _double(json['wkg']),
    activityId: (json['activityId'] as num?)?.toInt(),
    date: DateTime.tryParse(json['date'] as String? ?? ''),
    name: json['name'] as String?,
    recentWatts: _int(json['recentWatts']),
    weightKg: (json['weightKg'] as num?)?.toDouble(),
  );
}

// 라이더 성향 (스프린터 · 펀처 · 퍼서 · TT · 올라운더)과 축별 점수
class RiderType {
  const RiderType({
    required this.type,
    required this.label,
    required this.description,
    this.scores = const [],
  });

  final String type; // sprinter · puncheur · pursuiter · tt · allrounder · unknown
  final String label;
  final String description;
  final List<TypeScore> scores;

  factory RiderType.fromJson(Map<String, dynamic> json) => RiderType(
    type: json['type'] as String? ?? 'unknown',
    label: json['label'] as String? ?? '판정 불가',
    description: json['description'] as String? ?? '',
    scores: _list(json['scores'], TypeScore.fromJson),
  );
}

class TypeScore {
  const TypeScore({
    required this.key,
    required this.label,
    required this.wkg,
    required this.score,
  });

  final String key;
  final String label;
  final double wkg;
  final int score; // 0~100

  factory TypeScore.fromJson(Map<String, dynamic> json) => TypeScore(
    key: json['key'] as String? ?? '',
    label: json['label'] as String? ?? '',
    wkg: _double(json['wkg']),
    score: _int(json['score']).clamp(0, 100),
  );
}

// 파워 존 하나에 머문 시간 (설정 FTP 기준, 코스팅 포함)
class ZoneTime {
  const ZoneTime({
    required this.zone,
    required this.label,
    required this.fromW,
    this.toW,
    required this.seconds,
    required this.pct,
  });

  final String zone; // Z1
  final String label; // 회복
  final int fromW;
  final int? toW; // 마지막 존은 상한 없음
  final int seconds;
  final double pct;

  String get range => toW == null ? '${fromW}W+' : '$fromW–${toW}W';

  factory ZoneTime.fromJson(Map<String, dynamic> json) => ZoneTime(
    zone: json['zone'] as String? ?? '',
    label: json['label'] as String? ?? '',
    fromW: _int(json['fromW']),
    toW: (json['toW'] as num?)?.toInt(),
    seconds: _int(json['seconds']),
    pct: _double(json['pct']),
  );
}

// 피로 저항: 누적 일(kJ) 구간별 최고 파워와 장거리 시간별 파워 · 심박
class Durability {
  const Durability({
    this.bands = const [],
    this.retention5mPct,
    this.retention20mPct,
    this.avgFadePct,
    this.longRides = const [],
  });

  final List<WorkBand> bands;
  final int? retention5mPct; // 2000kJ 이후 최고 5분 / 전체 최고 5분
  final int? retention20mPct;
  final double? avgFadePct; // 장거리 후반 파워 변화 평균 (%)
  final List<LongRide> longRides; // 최신순

  factory Durability.fromJson(Map<String, dynamic> json) => Durability(
    bands: _list(json['bands'], WorkBand.fromJson),
    retention5mPct: (json['retention5mPct'] as num?)?.toInt(),
    retention20mPct: (json['retention20mPct'] as num?)?.toInt(),
    avgFadePct: (json['avgFadePct'] as num?)?.toDouble(),
    longRides: _list(json['longRides'], LongRide.fromJson),
  );
}

class WorkBand {
  const WorkBand({
    required this.label,
    required this.fromKj,
    required this.best5m,
    required this.best20m,
  });

  final String label;
  final int fromKj;
  final int best5m; // 0 이면 기록 없음
  final int best20m;

  factory WorkBand.fromJson(Map<String, dynamic> json) => WorkBand(
    label: json['label'] as String? ?? '',
    fromKj: _int(json['fromKj']),
    best5m: _int(json['best5m']),
    best20m: _int(json['best20m']),
  );
}

// 4시간 이상 라이딩의 시간대별 평균 파워 · 심박
class LongRide {
  const LongRide({
    required this.activityId,
    this.name,
    this.date,
    required this.km,
    required this.hours,
    required this.np,
    required this.kj,
    this.fadePct,
    this.hrDriftPct,
    this.hourly = const [],
  });

  final int activityId;
  final String? name;
  final DateTime? date;
  final double km;
  final double hours;
  final int np;
  final int kj;
  final double? fadePct; // 처음 1/4 대비 마지막 1/4 평균 파워 변화 (%)
  final int? hrDriftPct; // 같은 파워에 심박이 오른 정도 (%)
  final List<HourPoint> hourly;

  factory LongRide.fromJson(Map<String, dynamic> json) => LongRide(
    activityId: _int(json['activityId']),
    name: json['name'] as String?,
    date: DateTime.tryParse(json['date'] as String? ?? ''),
    km: _double(json['km']),
    hours: _double(json['hours']),
    np: _int(json['np']),
    kj: _int(json['kj']),
    fadePct: (json['fadePct'] as num?)?.toDouble(),
    hrDriftPct: (json['hrDriftPct'] as num?)?.toInt(),
    hourly: _list(json['hourly'], HourPoint.fromJson),
  );
}

class HourPoint {
  const HourPoint({required this.hour, required this.power, this.hr});

  final int hour; // 1 부터
  final int power;
  final int? hr;

  factory HourPoint.fromJson(Map<String, dynamic> json) => HourPoint(
    hour: _int(json['hour']),
    power: _int(json['power']),
    hr: (json['hr'] as num?)?.toInt(),
  );
}

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

double _double(Object? v) => (v as num?)?.toDouble() ?? 0;

List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) parse) => [
  for (final e in v as List? ?? const [])
    if (e is Map<String, dynamic>) parse(e),
];

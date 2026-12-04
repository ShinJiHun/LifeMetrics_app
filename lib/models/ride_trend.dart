// 동계 훈련 추이 (GET /api/ride/trend): 파워 라이딩마다 EF · 심박 드리프트 · 케이던스 지표
class RideTrendPoint {
  const RideTrendPoint({
    required this.id,
    required this.date,
    this.name,
    required this.km,
    this.bikeId,
    required this.movingSec,
    this.np,
    this.avgHr,
    this.ef,
    this.driftPct,
    this.avgCadence,
    this.lowCadencePct,
    this.grindPct,
  });

  factory RideTrendPoint.fromJson(Map<String, dynamic> j) => RideTrendPoint(
    id: (j['activityId'] as num).toInt(),
    date: DateTime.parse(j['date'] as String),
    name: j['name'] as String?,
    km: (j['km'] as num?)?.toDouble() ?? 0,
    bikeId: (j['bikeId'] as num?)?.toInt(),
    movingSec: (j['movingSec'] as num?)?.toInt() ?? 0,
    np: (j['np'] as num?)?.toInt(),
    avgHr: (j['avgHr'] as num?)?.toInt(),
    ef: (j['ef'] as num?)?.toDouble(),
    driftPct: (j['driftPct'] as num?)?.toDouble(),
    avgCadence: (j['avgCadence'] as num?)?.toInt(),
    lowCadencePct: (j['lowCadencePct'] as num?)?.toDouble(),
    grindPct: (j['grindPct'] as num?)?.toDouble(),
  );

  final int id;
  final DateTime date;
  final String? name;
  final double km;
  final int? bikeId;
  final int movingSec;
  final int? np;
  final int? avgHr;
  final double? ef; // NP ÷ 평균 심박
  final double? driftPct; // 앞 절반 대비 뒤 절반 효율 하락 (%)
  final int? avgCadence;
  final double? lowCadencePct; // 70rpm 미만 비율
  final double? grindPct; // 70rpm 미만 + FTP 75% 이상 비율
}

// 한 주 (월요일 시작) 묶음. 비율과 평균은 이동 시간으로 가중
class TrendWeek {
  const TrendWeek({
    required this.start,
    required this.rides,
    required this.hours,
    this.ef,
    this.drift,
    this.cadence,
    this.grind,
  });

  final DateTime start;
  final int rides;
  final double hours;
  final double? ef;
  final double? drift;
  final double? cadence;
  final double? grind;
}

// 기간 요약 (최근 4주 vs 그 전 4주 비교용)
class TrendSummary {
  const TrendSummary({required this.rides, this.ef, this.drift, this.cadence, this.grind});

  final int rides;
  final double? ef;
  final double? drift;
  final double? cadence;
  final double? grind;
}

class RideTrend {
  const RideTrend({required this.ftp, required this.rides});

  factory RideTrend.fromJson(Map<String, dynamic> j) => RideTrend(
    ftp: (j['ftp'] as num?)?.toInt() ?? 0,
    rides: [
      for (final r in j['rides'] as List? ?? const [])
        if (r is Map<String, dynamic>) RideTrendPoint.fromJson(r),
    ]..sort((a, b) => a.date.compareTo(b.date)),
  );

  final int ftp;
  final List<RideTrendPoint> rides;

  // 드리프트는 1시간 이상 라이딩에서만 나와서, 장거리 목록용
  List<RideTrendPoint> get driftRides => rides.where((r) => r.driftPct != null).toList();

  static DateTime weekStart(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  // 이동 시간 가중 평균 (값이 없는 라이딩은 뺌)
  static double? _avg(Iterable<RideTrendPoint> rs, num? Function(RideTrendPoint) f) {
    double sum = 0, w = 0;
    for (final r in rs) {
      final v = f(r);
      if (v == null) continue;
      sum += v * r.movingSec;
      w += r.movingSec;
    }
    return w > 0 ? sum / w : null;
  }

  static TrendSummary summarize(Iterable<RideTrendPoint> rs) => TrendSummary(
    rides: rs.length,
    ef: _avg(rs, (r) => r.ef),
    drift: _avg(rs, (r) => r.driftPct),
    cadence: _avg(rs, (r) => r.avgCadence),
    grind: _avg(rs, (r) => r.grindPct),
  );

  // 라이딩이 있는 주만, 오래된 순
  List<TrendWeek> weeks() {
    final byWeek = <DateTime, List<RideTrendPoint>>{};
    for (final r in rides) {
      byWeek.putIfAbsent(weekStart(r.date), () => []).add(r);
    }
    final keys = byWeek.keys.toList()..sort();
    return [
      for (final k in keys)
        TrendWeek(
          start: k,
          rides: byWeek[k]!.length,
          hours: byWeek[k]!.fold<int>(0, (s, r) => s + r.movingSec) / 3600,
          ef: _avg(byWeek[k]!, (r) => r.ef),
          drift: _avg(byWeek[k]!, (r) => r.driftPct),
          cadence: _avg(byWeek[k]!, (r) => r.avgCadence),
          grind: _avg(byWeek[k]!, (r) => r.grindPct),
        ),
    ];
  }

  // 최근 4주와 그 전 4주 (today 가 속한 주까지)
  (TrendSummary, TrendSummary) recentVsBefore(DateTime today) {
    final end = weekStart(today).add(const Duration(days: 7));
    final mid = end.subtract(const Duration(days: 28));
    final start = mid.subtract(const Duration(days: 28));
    bool inRange(RideTrendPoint r, DateTime a, DateTime b) => !r.date.isBefore(a) && r.date.isBefore(b);
    return (
      summarize(rides.where((r) => inRange(r, mid, end))),
      summarize(rides.where((r) => inRange(r, start, mid))),
    );
  }
}

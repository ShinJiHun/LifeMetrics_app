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

  // 뒤 절반이 앞보다 5% 넘게 '더 효율적'이면 심박 센서 튐 · 기록 겹침 같은 측정 문제로 봄
  static const driftFloor = -5.0;

  bool get driftSuspicious => driftPct != null && driftPct! < driftFloor;

  // 평균에 넣을 드리프트 (측정 문제로 보이는 값은 뺌)
  double? get driftValue => driftSuspicious ? null : driftPct;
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

  // 한 자전거 기록만 (null 이면 그대로)
  RideTrend forBike(int? bikeId) =>
      bikeId == null ? this : RideTrend(ftp: ftp, rides: rides.where((r) => r.bikeId == bikeId).toList());

  // 자전거별 라이딩 수 (많은 순). 자전거가 없는 기록은 빼고 셈
  List<(int, int)> get bikeCounts {
    final counts = <int, int>{};
    for (final r in rides) {
      if (r.bikeId case final id?) counts[id] = (counts[id] ?? 0) + 1;
    }
    return counts.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => b.$2.compareTo(a.$2));
  }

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
    drift: _avg(rs, (r) => r.driftValue),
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
          drift: _avg(byWeek[k]!, (r) => r.driftValue),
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

// ── 해석 ─────────────────────────────────────────────

// 자전거별 요약 (이름, 요약)
typedef BikeSummary = (String, TrendSummary);

extension RideTrendInsight on RideTrend {
  // 자전거가 둘 이상일 때 자전거별 요약 (라이딩 수 많은 순)
  List<BikeSummary> bikeSummaries(Map<int, String> names) => [
    for (final (id, _) in bikeCounts)
      (names[id] ?? '자전거 $id', RideTrend.summarize(rides.where((r) => r.bikeId == id))),
  ];

  // 그래프를 말로: 바로 계산하는 짧은 해석 몇 줄
  List<String> insights({Map<int, String> bikeNames = const {}}) {
    final out = <String>[];
    final weeks = this.weeks();
    String md(DateTime d) => '${d.month}/${d.day}';

    // EF: 최고 주 · 최저 주 · 최근 주
    final efWeeks = [for (final w in weeks) if (w.ef != null) w];
    if (efWeeks.length >= 3) {
      final best = efWeeks.reduce((a, b) => a.ef! >= b.ef! ? a : b);
      final worst = efWeeks.reduce((a, b) => a.ef! <= b.ef! ? a : b);
      final last = efWeeks.last;
      final gap = (last.ef! / best.ef! - 1) * 100;
      out.add(gap > -3
          ? '효율 지수는 최근(${md(last.start)} 주 ${last.ef!.toStringAsFixed(2)})이 최고 수준이에요.'
          : '효율 지수는 ${md(best.start)} 주가 최고(${best.ef!.toStringAsFixed(2)})였고, '
                '최근(${md(last.start)} 주 ${last.ef!.toStringAsFixed(2)})은 그보다 ${gap.abs().round()}% 낮아요.');
      if (worst.start.month >= 7 && worst.start.month <= 8) {
        out.add('효율 지수가 가장 낮았던 건 ${md(worst.start)} 주(${worst.ef!.toStringAsFixed(2)})예요. '
            '한여름이라 더위로 심박이 올라간 영향이 섞였을 수 있어요.');
      }
    }

    // 케이던스: 최근 4주 평균 vs 85, 가장 좋았던 주
    final cadWeeks = [for (final w in weeks) if (w.cadence != null) w];
    if (cadWeeks.isNotEmpty) {
      final recent = cadWeeks.length > 4 ? cadWeeks.sublist(cadWeeks.length - 4) : cadWeeks;
      final avg = recent.fold<double>(0, (s, w) => s + w.cadence!) / recent.length;
      final best = cadWeeks.reduce((a, b) => a.cadence! >= b.cadence! ? a : b);
      out.add('최근 ${recent.length}주 평균 케이던스는 ${avg.round()}rpm으로 목표 85rpm보다 '
          '${(85 - avg).round()}rpm ${avg < 85 ? '낮아요' : '높아요'}. '
          '가장 높았던 건 ${md(best.start)} 주 ${best.cadence!.round()}rpm이에요.');
    }

    // 누르기: 목표 15% 를 넘은 주 비율
    final grindWeeks = [for (final w in weeks) if (w.grind != null) w];
    if (grindWeeks.isNotEmpty) {
      final over = grindWeeks.where((w) => w.grind! > 15).length;
      final last = grindWeeks.last;
      out.add('누르기 비율은 ${grindWeeks.length}주 중 $over주가 목표 15%를 넘었고, '
          '최근 주는 ${last.grind!.toStringAsFixed(1)}%예요.');
    }

    // 드리프트: 5% 미만 비율, 큰 값 중 전날도 탄 날
    final drifts = [for (final r in rides) if (r.driftValue != null) r];
    if (drifts.isNotEmpty) {
      final good = drifts.where((r) => r.driftValue! < 5).length;
      final ridden = {for (final r in rides) DateTime(r.date.year, r.date.month, r.date.day)};
      final tired = [
        for (final r in drifts)
          if (r.driftValue! >= 10 &&
              ridden.contains(DateTime(r.date.year, r.date.month, r.date.day - 1)))
            r,
      ];
      out.add('1시간 이상 라이딩 ${drifts.length}회 중 $good회가 드리프트 5% 미만이라 지구력은 잘 버티고 있어요.'
          '${tired.isEmpty ? '' : ' 드리프트가 컸던 ${tired.map((r) => md(r.date)).join(', ')}은 전날도 탄 날이에요.'}');
    }

    // 자전거별: EF · 케이던스 · 누르기 비교
    final bikes = bikeSummaries(bikeNames);
    if (bikes.length > 1) {
      String f(TrendSummary s) => [
        if (s.ef != null) 'EF ${s.ef!.toStringAsFixed(2)}',
        if (s.cadence != null) '${s.cadence!.round()}rpm',
        if (s.grind != null) '누르기 ${s.grind!.round()}%',
      ].join(' · ');
      out.add('자전거별: ${[for (final (name, s) in bikes.take(3)) '$name ${f(s)}'].join(' / ')}');
    }
    return out;
  }

  // AI 코치에 보낼 질문: 주별 수치 · 자전거별 요약 · 드리프트 목록
  String coachPrompt({Map<int, String> bikeNames = const {}, String? bikeName}) {
    String n(double? v, [int d = 0]) => v == null ? '-' : v.toStringAsFixed(d);
    final b = StringBuffer()
      ..writeln('LifeMetrics 라이딩 분석의 "동계 추이" 데이터야. FTP $ftp W.'
          '${bikeName == null ? '' : ' (자전거: $bikeName 기록만)'}')
      ..writeln('지표: EF=NP÷평균심박, 드리프트=앞 절반 대비 뒤 절반 효율 하락(%), '
          '누르기=70rpm 미만 + FTP 75% 이상 시간 비율(%). 7월 초에 예거 마리온 D8(43/30×10-36)에서 '
          '거스토 GTR Pro(50/34×11-34)로 바꿨어.')
      ..writeln()
      ..writeln('주별 (주 시작 | 라이딩 수 | 시간 | EF | 드리프트 | 케이던스 | 누르기)');
    for (final w in weeks()) {
      b.writeln('${w.start.month}/${w.start.day} | ${w.rides} | ${n(w.hours, 1)}h | ${n(w.ef, 2)} | '
          '${n(w.drift, 1)} | ${n(w.cadence)} | ${n(w.grind, 1)}');
    }
    final bikes = bikeSummaries(bikeNames);
    if (bikes.length > 1) {
      b
        ..writeln()
        ..writeln('자전거별 (라이딩 수 | EF | 드리프트 | 케이던스 | 누르기)');
      for (final (name, s) in bikes) {
        b.writeln('$name | ${s.rides} | ${n(s.ef, 2)} | ${n(s.drift, 1)} | ${n(s.cadence)} | ${n(s.grind, 1)}');
      }
    }
    final drifts = [for (final r in rides) if (r.driftPct != null) r];
    if (drifts.isNotEmpty) {
      b
        ..writeln()
        ..writeln('장거리 드리프트 (날짜 | 이름 | km | 드리프트%, -5% 아래는 측정 문제로 봄)');
      for (final r in drifts.reversed.take(12)) {
        b.writeln('${r.date.month}/${r.date.day} | ${r.name ?? '-'} | ${n(r.km)} | ${n(r.driftPct, 1)}');
      }
    }
    b
      ..writeln()
      ..writeln('이 추이를 동계 훈련 관점에서 해석해 줘. 더위 · 자전거 변경 영향과 실제 체력 변화를 구분하고, '
          '2027 PBP 를 목표로 다음 4주 동안 할 일 3가지를 구체적으로 (케이던스 · 기어 · 강도) 알려 줘. 짧게.');
    return b.toString();
  }
}

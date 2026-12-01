import 'power_profile.dart';
import 'randonneuring.dart';

// 랜도너 목표 거리와, 내 기록을 견줄 참고 기준.
// 제한 시간은 ACP 규정: 200km 13시간 30분 · 300km 20시간 · 400km 27시간 · 600km 40시간 ·
// 1000km 75시간 · 1200km(PBP 등) 90시간. 1200 의 자격 시리즈는 PBP 규정(전해 11월부터 SR 시리즈).
// 나머지 목표치(IF · 후반 유지 · 심박 드리프트 · 피로 저항 · 체력)는 장거리 페이싱에서 흔히 쓰는
// 범위를 앱이 거리별로 정한 참고값이라, 합격선이 아니라 방향을 보는 용도
enum RandoGoal {
  b200(200, 13.5, rest: 1.5, maxIf: 0.70, minFadePct: -12, maxHrDriftPct: 10, minRetention5mPct: 75, minCtl: 35, minLongestKm: 0),
  b300(300, 20, rest: 2.5, maxIf: 0.68, minFadePct: -10, maxHrDriftPct: 8, minRetention5mPct: 80, minCtl: 40, minLongestKm: 200),
  b400(400, 27, rest: 4, maxIf: 0.66, minFadePct: -10, maxHrDriftPct: 8, minRetention5mPct: 80, minCtl: 45, minLongestKm: 300),
  b600(600, 40, rest: 8, maxIf: 0.65, minFadePct: -8, maxHrDriftPct: 6, minRetention5mPct: 85, minCtl: 50, minLongestKm: 400),
  b1000(1000, 75, rest: 16, maxIf: 0.63, minFadePct: -8, maxHrDriftPct: 5, minRetention5mPct: 85, minCtl: 55, minLongestKm: 600),
  b1200(1200, 90, rest: 20, maxIf: 0.62, minFadePct: -8, maxHrDriftPct: 5, minRetention5mPct: 85, minCtl: 60, minLongestKm: 600);

  const RandoGoal(
    this.distanceKm,
    this.limitHours, {
    required double rest,
    required this.maxIf,
    required this.minFadePct,
    required this.maxHrDriftPct,
    required this.minRetention5mPct,
    required this.minCtl,
    required this.minLongestKm,
  }) : defaultRestHours = rest;

  final int distanceKm;
  final double limitHours;
  final double defaultRestHours; // 수면 · 보급 · 체크포인트로 안 달리는 시간 (처음 값)
  final double maxIf; // 장거리 NP / FTP 상한
  final double minFadePct; // 장거리 후반 파워 변화 하한
  final int maxHrDriftPct;
  final int minRetention5mPct; // 2000kJ 이후 5분 파워 유지율
  final int minCtl; // 대회 전 체력(CTL)
  final int minLongestKm; // 먼저 완주해 둘 공식 기록 (0 이면 없음)

  String get label => '${distanceKm}km';

  bool get isPbp => this == b1200;

  // 13.5 → 13시간 30분
  String get limitLabel {
    final h = limitHours.floor(), m = ((limitHours - h) * 60).round();
    return m == 0 ? '$h시간' : '$h시간 $m분';
  }

  String get detail => switch (this) {
    b200 => '랜도너의 시작, 평균 15km/h 이상이면 들어와요',
    b300 || b400 => '밤 주행이 들어가기 시작하는 거리',
    b600 => '수면을 짧게 넣는 거리, 200 · 300 · 400 과 묶어 SR 시리즈',
    b1000 => '이틀 이상 수면 계획이 필요한 거리',
    b1200 => 'PBP 같은 1200km 그랜드 랜도네, PBP 는 80 · 84시간 출발 그룹도 있음',
  };

  // 쉬는 시간을 빼고 남은 시간 안에 들어오려면 필요한 평균 주행 속도 (km/h)
  double requiredMovingSpeed(double restHours) =>
      distanceKm / (limitHours - restHours).clamp(1, limitHours);
}

enum CheckStatus { met, close, short, noData }

class TargetCheck {
  const TargetCheck({
    required this.title,
    required this.mine,
    required this.target,
    required this.status,
    this.hint,
  });

  final String title;
  final String mine; // 내 기록
  final String target; // 목표
  final CheckStatus status;
  final String? hint; // 부족할 때 할 일
}

// PBP 자격 시리즈를 셀 기간: 다음 PBP(2027, 2031 … 8월) 전해 11월 1일부터
DateTime pbpQualifyingFrom(DateTime now) {
  var year = now.year;
  while (year % 4 != 3 || !DateTime(year, 9).isAfter(now)) {
    year++;
  }
  return DateTime(year - 1, 11, 1);
}

// 높을수록 좋은 값: 목표의 [closeRatio] 이상이면 근접
CheckStatus _atLeast(num? mine, num target, {double closeRatio = 0.9}) =>
    mine == null
    ? CheckStatus.noData
    : mine >= target
    ? CheckStatus.met
    : mine >= target * closeRatio
    ? CheckStatus.close
    : CheckStatus.short;

// 낮을수록 좋은 값: 목표 + [closeBy] 까지 근접
CheckStatus _atMost(num? mine, num target, num closeBy) => mine == null
    ? CheckStatus.noData
    : mine <= target
    ? CheckStatus.met
    : mine <= target + closeBy
    ? CheckStatus.close
    : CheckStatus.short;

double? _avg(Iterable<num> v) =>
    v.isEmpty ? null : v.fold<double>(0, (s, x) => s + x) / v.length;

String _f(double v, [int digits = 1]) => v.toStringAsFixed(digits);

String _signed(num v) {
  final t = _f(v.toDouble());
  return '${v > 0 ? '+' : ''}${t.endsWith('.0') ? t.substring(0, t.length - 2) : t}';
}

// 목표 대회 기준으로 내 기록을 항목별로 비교.
// 장거리 값은 최근 4시간 이상 라이딩(최대 5회) 평균
List<TargetCheck> randoChecks({
  required RandoGoal goal,
  required double restHours,
  required PowerProfile profile,
  required double? ctl,
  required List<RandoResult> results,
  required DateTime now,
}) {
  final longRides = profile.durability.longRides.take(5).toList();
  final ftp = profile.ftpSetting;
  final checks = <TargetCheck>[];

  // 1. 주행 속도
  final needSpeed = goal.requiredMovingSpeed(restHours);
  final mySpeed = _avg([
    for (final r in longRides)
      if (r.hours > 0) r.km / r.hours,
  ]);
  checks.add(
    TargetCheck(
      title: '장거리 주행 속도',
      mine: mySpeed == null ? '-' : '${_f(mySpeed)} km/h',
      target: '${_f(needSpeed)} km/h 이상',
      status: _atLeast(mySpeed, needSpeed, closeRatio: 0.95),
      hint: '쉬는 시간을 줄이거나, 같은 힘으로 더 빨리 가도록 자세 · 장비 · 평지 페이스를 다듬어요',
    ),
  );

  // 2. 페이싱 강도
  final myIf = ftp <= 0
      ? null
      : _avg([
          for (final r in longRides)
            if (r.np > 0) r.np / ftp,
        ]);
  checks.add(
    TargetCheck(
      title: '장거리 강도 (IF)',
      mine: myIf == null ? '-' : _f(myIf, 2),
      target: '${_f(goal.maxIf, 2)} 이하',
      status: _atMost(myIf, goal.maxIf, 0.05),
      hint: '초반 오르막에서 FTP 의 ${(goal.maxIf * 100 + 15).round()}% 를 넘지 않게 상한을 정해 두세요',
    ),
  );

  // 3. 후반 파워 유지
  final myFade = _avg([
    for (final r in longRides) ?r.fadePct,
  ]);
  checks.add(
    TargetCheck(
      title: '후반 파워 유지',
      mine: myFade == null ? '-' : '${_signed(myFade)}%',
      target: '${_signed(goal.minFadePct)}% 이상',
      // 음수끼리 비교라 부호를 뒤집어 '낮을수록 좋음'으로
      status: _atMost(myFade == null ? null : -myFade, -goal.minFadePct, 5),
      hint: '처음 1/4 을 더 낮게 시작하고, 한 시간에 60~90g 탄수화물을 꾸준히 먹어요',
    ),
  );

  // 4. 심박 드리프트
  final myDrift = _avg([
    for (final r in longRides) ?r.hrDriftPct,
  ]);
  checks.add(
    TargetCheck(
      title: '심박 드리프트',
      mine: myDrift == null ? '-' : '${_signed(myDrift)}%',
      target: '+${goal.maxHrDriftPct}% 이하',
      status: _atMost(myDrift, goal.maxHrDriftPct, 3),
      hint: 'Z2 로 3~4시간 이상 타는 날을 늘리고, 수분 · 전해질을 챙겨요',
    ),
  );

  // 5. 피로 저항
  final ret = profile.durability.retention5mPct;
  checks.add(
    TargetCheck(
      title: '피로 저항 (2000kJ 후 5분)',
      mine: ret == null ? '-' : '$ret%',
      target: '${goal.minRetention5mPct}% 이상',
      status: _atLeast(ret, goal.minRetention5mPct, closeRatio: 0.94),
      hint: '긴 라이딩 후반에 5분 템포 · 스윗스팟 구간을 넣어 지친 상태의 힘을 길러요',
    ),
  );

  // 6. 체력
  checks.add(
    TargetCheck(
      title: '체력 (CTL)',
      mine: ctl == null ? '-' : '${ctl.round()}',
      target: '${goal.minCtl} 이상 (대회 전)',
      status: _atLeast(ctl, goal.minCtl, closeRatio: 0.8),
      hint: '주당 훈련량을 한 번에 늘리기보다 한 주에 CTL 3~5 정도씩 올려요',
    ),
  );

  // 7. 가장 긴 공식 완주 · 8. 자격 시리즈
  final finished = results.where((r) => r.finished).toList();
  final longest = finished.fold<int>(0, (m, r) => r.distanceKm > m ? r.distanceKm : m);
  if (goal.minLongestKm > 0) {
      checks.add(
      TargetCheck(
        title: '가장 긴 완주',
        mine: longest == 0 ? '-' : '${longest}km',
        target: '${goal.minLongestKm}km 이상',
        status: longest == 0
            ? CheckStatus.noData
            : _atLeast(longest, goal.minLongestKm, closeRatio: 0.66),
        hint: '한 단계씩 거리를 늘려 밤샘 · 수면 계획을 미리 겪어 봐요',
      ),
    );
  }

  // 600km 이상은 SR 시리즈, 1200km 는 PBP 자격 기간 기준
  if (goal.distanceKm >= 600) {
    final from = goal.isPbp ? pbpQualifyingFrom(now) : DateTime(now.year);
    final done = {
      for (final r in finished)
        if (r.eventType == 'BREVET' && !r.date.isBefore(from) && r.nominalKm != null)
          r.nominalKm!,
    };
    final series = RandoCareer.srSeries;
    final count = series.where(done.contains).length;
    checks.add(
      TargetCheck(
        title: goal.isPbp ? 'PBP 자격 시리즈' : '올해 SR 시리즈',
        mine: series.map((d) => done.contains(d) ? '$d✓' : '$d').join(' · '),
        target:
            '${from.year}.${from.month}.${from.day} 이후 200 · 300 · 400 · 600 브레베',
        status: count == series.length
            ? CheckStatus.met
            : count >= 2
            ? CheckStatus.close
            : CheckStatus.short,
        hint: '협회 브레베 일정에서 남은 거리를 골라 두세요',
      ),
    );
  }

  return checks;
}

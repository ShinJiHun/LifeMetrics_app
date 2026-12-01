import 'ride.dart';

// 라이덕 · 트레이닝피크스의 체력(CTL) · 피로(ATL) · 컨디션(TSB).
// TSS 는 NP 로 계산하고, NP 가 없는 라이딩만 평균 파워로 추정함
// (평균 파워는 코스팅이 많으면 NP 보다 낮게 나옴). 파워 없는 라이딩은 0 으로 셈
const ctlDays = 42;
const atlDays = 7;

// 부하 계산에 쓸 파워: NP, 없으면 평균 파워
double? loadPower(Ride ride) {
  final np = ride.normalizedPower;
  return np != null && np > 0 ? np : ride.avgPower;
}

// TSS = 시간(h) × IF² × 100, IF = NP(없으면 평균 파워) / FTP
double? estimateTss(Ride ride, int ftp) {
  final p = loadPower(ride), s = ride.movingSeconds;
  if (p == null || p <= 0 || s == null || s <= 0 || ftp <= 0) return null;
  final intensity = p / ftp;
  return s / 3600 * intensity * intensity * 100;
}

class LoadDay {
  const LoadDay({
    required this.day,
    required this.tss,
    required this.ctl,
    required this.atl,
    required this.tsb,
  });

  final DateTime day; // 자정
  final double tss; // 그날 TSS 합
  final double ctl; // 체력: 42일 지수 평균
  final double atl; // 피로: 7일 지수 평균
  final double tsb; // 컨디션: 전날 체력 - 전날 피로
}

// [from] ~ [to] 하루씩. [from] 전 기록은 0 부터 쌓아 올라가므로, 보여줄 기간보다
// 몇 달 앞에서 시작해 잘라 쓰는 게 좋음
List<LoadDay> trainingLoad(
  List<Ride> rides,
  int ftp, {
  required DateTime from,
  required DateTime to,
}) {
  final start = _date(from), end = _date(to);
  final tssByDay = <DateTime, double>{};
  for (final r in rides) {
    final tss = estimateTss(r, ftp);
    if (tss == null) continue;
    final d = _date(r.startTime);
    tssByDay[d] = (tssByDay[d] ?? 0) + tss;
  }

  final out = <LoadDay>[];
  var ctl = 0.0, atl = 0.0;
  // DST 없는 KST 라도 Duration 더하기 대신 날짜 필드로 하루씩 넘김
  for (var d = start; !d.isAfter(end); d = DateTime(d.year, d.month, d.day + 1)) {
    final tsb = ctl - atl;
    final tss = tssByDay[d] ?? 0;
    ctl += (tss - ctl) / ctlDays;
    atl += (tss - atl) / atlDays;
    out.add(LoadDay(day: d, tss: tss, ctl: ctl, atl: atl, tsb: tsb));
  }
  return out;
}

// 컨디션(TSB) 구간 안내
enum LoadCondition {
  detraining('쉼이 길어요', '체력이 빠지는 중이에요. 가볍게라도 다시 시작해 보세요'),
  fresh('상쾌해요', '피로가 풀려 기록 도전 · 대회에 좋은 상태예요'),
  neutral('유지', '체력과 피로가 균형을 이루고 있어요'),
  productive('훈련 효과 구간', '피로가 쌓였지만 체력이 오르는 구간이에요'),
  overload('과부하 주의', '피로가 많이 쌓였어요. 회복일을 넣어 주세요');

  const LoadCondition(this.label, this.advice);

  final String label;
  final String advice;

  static LoadCondition of(double tsb) => tsb > 25
      ? detraining
      : tsb > 5
      ? fresh
      : tsb >= -10
      ? neutral
      : tsb >= -30
      ? productive
      : overload;
}

DateTime _date(DateTime t) => DateTime(t.year, t.month, t.day);

import 'knee_load.dart';

// 장거리 페이싱 점검 (GET /api/activity/{id}/analytics 의 streams 로 계산).
// 서버 streams 는 거리 구간(약 800개) 평균값이라, 구간마다 거리 ÷ 속도로 주행 시간을 쌓아
// 시간대로 나눔. 멈춘 구간(속도 3km/h 미만)은 빼고, 페달을 안 돌린 구간(파워 0)은 넣음
class PacingPoint {
  const PacingPoint({required this.km, this.speed, this.power, this.hr});

  final double km; // 누적 거리
  final double? speed; // km/h
  final int? power; // W
  final int? hr;

  factory PacingPoint.fromJson(Map<String, dynamic> j) => PacingPoint(
    km: (j['km'] as num?)?.toDouble() ?? 0,
    speed: (j['speed'] as num?)?.toDouble(),
    power: (j['power'] as num?)?.toInt(),
    hr: (j['hr'] as num?)?.toInt(),
  );
}

class RidePacingData {
  const RidePacingData({required this.points, this.ftp, this.np, this.kneeLoad});

  final List<PacingPoint> points;
  final int? ftp; // 존 설정의 FTP
  final int? np;
  final KneeLoad? kneeLoad; // 같은 응답의 무릎 부하 (케이던스 · FTP 없으면 null)

  factory RidePacingData.fromJson(Map<String, dynamic> j) => RidePacingData(
    points: [
      for (final p in j['streams'] as List? ?? const [])
        if (p is Map<String, dynamic>) PacingPoint.fromJson(p),
    ],
    ftp: ((j['zoneSetting'] as Map?)?['ftp'] as num?)?.toInt(),
    np: (j['normalizedPower'] as num?)?.toInt(),
    kneeLoad: KneeLoad.fromJson(j['kneeLoad']),
  );
}

// 주행 1시간마다
class PacingHour {
  const PacingHour({
    required this.hour,
    required this.avgPower,
    this.avgHr,
    required this.overCapSec,
  });

  final int hour; // 1 부터
  final double avgPower;
  final double? avgHr;
  final double overCapSec; // 상한을 넘은 시간
}

class PacingReport {
  const PacingReport({
    required this.ftp,
    required this.cap,
    required this.movingSec,
    required this.first2hAvg,
    required this.first2hSec,
    required this.first2hOverSec,
    required this.hours,
    this.fadePct,
  });

  // 장거리 초반 상한: FTP 의 67% (랜도너 목표의 1200km 목표 IF 0.62 ~ 200km 0.70 사이)
  static const capRatio = 0.67;
  static const _stopKmh = 3.0;

  final int ftp;
  final int cap; // W
  final double movingSec;
  final double first2hAvg; // 첫 2시간 평균 파워
  final double first2hSec; // 첫 2시간 중 실제로 잰 시간 (2시간보다 짧은 라이딩이면 그만큼)
  final double first2hOverSec; // 그중 상한을 넘은 시간
  final List<PacingHour> hours;
  final double? fadePct; // 마지막 1/4 평균 파워 ÷ 처음 1/4 - 1 (%)

  double get first2hOverPct => first2hSec > 0 ? first2hOverSec / first2hSec * 100 : 0;

  // 초반 2시간 판정
  String get verdict => first2hOverPct < 10
      ? '초반을 잘 눌렀어요'
      : first2hOverPct < 25
      ? '초반이 조금 셌어요'
      : '초반 오버페이스';

  // 파워가 없거나 주행 1시간 미만, FTP 를 모르면 null
  static PacingReport? from(RidePacingData d) {
    final ftp = d.ftp;
    if (ftp == null || ftp <= 0) return null;
    final cap = (ftp * capRatio).round();

    // (주행 시작 시각 s, 시간 s, 파워, 심박)
    final segs = <(double, double, double, int?)>[];
    var t = 0.0;
    var hasPower = false;
    for (var i = 1; i < d.points.length; i++) {
      final p = d.points[i];
      final dkm = p.km - d.points[i - 1].km;
      final v = p.speed;
      if (dkm <= 0 || v == null || v < _stopKmh) continue;
      final dt = dkm / v * 3600;
      if (p.power != null) hasPower = true;
      segs.add((t, dt, (p.power ?? 0).toDouble(), p.hr));
      t += dt;
    }
    if (!hasPower || t < 3600) return null;

    double avgPower(bool Function(double start) take) {
      var w = 0.0, s = 0.0;
      for (final (start, dt, pw, _) in segs) {
        if (!take(start)) continue;
        w += pw * dt;
        s += dt;
      }
      return s > 0 ? w / s : 0;
    }

    var f2Sec = 0.0, f2Over = 0.0;
    for (final (start, dt, pw, _) in segs) {
      if (start >= 7200) break;
      f2Sec += dt;
      if (pw > cap) f2Over += dt;
    }

    final hours = <PacingHour>[];
    final n = (t / 3600).ceil();
    for (var h = 0; h < n; h++) {
      var w = 0.0, s = 0.0, hrW = 0.0, hrS = 0.0, over = 0.0;
      for (final (start, dt, pw, hr) in segs) {
        if (start < h * 3600 || start >= (h + 1) * 3600) continue;
        w += pw * dt;
        s += dt;
        if (pw > cap) over += dt;
        if (hr != null) {
          hrW += hr * dt;
          hrS += dt;
        }
      }
      // 마지막 시간이 10분도 안 되면 막대로 그리지 않음
      if (s < 600) continue;
      hours.add(
        PacingHour(
          hour: h + 1,
          avgPower: w / s,
          avgHr: hrS > 0 ? hrW / hrS : null,
          overCapSec: over,
        ),
      );
    }

    final firstQ = avgPower((s) => s < t / 4);
    final lastQ = avgPower((s) => s >= t * 3 / 4);
    return PacingReport(
      ftp: ftp,
      cap: cap,
      movingSec: t,
      first2hAvg: avgPower((s) => s < 7200),
      first2hSec: f2Sec,
      first2hOverSec: f2Over,
      hours: hours,
      fadePct: firstQ > 0 ? (lastQ / firstQ - 1) * 100 : null,
    );
  }
}

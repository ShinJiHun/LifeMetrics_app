import 'ride.dart';

// 공용 자전거(따릉이) 이용 집계. 내 장비가 아니라서 장비 이력에 넣지 않고 라이딩 종류로 모음
class DdareungiStats {
  const DdareungiStats({
    required this.count,
    required this.km,
    required this.seconds,
    required this.calories,
    this.last,
  });

  final int count;
  final double km;
  final int seconds; // 이동 시간
  final int calories;
  final DateTime? last; // 마지막 이용

  bool get isEmpty => count == 0;

  // [rides] 중 따릉이만, [since] 를 주면 그 이후만
  factory DdareungiStats.of(List<Ride> rides, {DateTime? since}) {
    final list = [
      for (final r in rides)
        if (r.rideType == RideType.ddareungi &&
            (since == null || !r.startTime.isBefore(since)))
          r,
    ];
    DateTime? last;
    for (final r in list) {
      if (last == null || r.startTime.isAfter(last)) last = r.startTime;
    }
    return DdareungiStats(
      count: list.length,
      km: list.fold(0.0, (s, r) => s + (r.distanceMeters ?? 0) / 1000),
      seconds: list.fold(0, (s, r) => s + (r.movingSeconds ?? 0)),
      calories: list.fold(0, (s, r) => s + (r.calories ?? 0)),
      last: last,
    );
  }
}

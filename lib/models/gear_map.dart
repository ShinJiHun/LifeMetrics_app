import 'dart:math' as math;

import 'bike.dart';

// 기어 지도: 자전거의 체인링 · 카세트로 기어마다 "85rpm 으로 돌리면 몇 km/h" 를 계산해
// 상황(급경사 ~ 내리막) 구간으로 나누고, 실제 기어 사용량(GET /api/bikes/{id}/gear-usage)을 겹쳐 봄
enum GearZone {
  climb('급경사', 0xFFF0997B),
  hill('오르막', 0xFFFAC775),
  cruise('순항', 0xFF5DCAA5),
  fast('빠른 평지', 0xFF85B7EB),
  tail('뒷바람', 0xFFAFA9EC),
  down('내리막', 0xFFB4B2A9),
  avoid('피하기', 0xFFE24B4A);

  const GearZone(this.label, this.argb);

  final String label;
  final int argb;
}

// 실제 사용량 (한 기어 조합, 지형별)
class GearComboUse {
  double flatSec = 0, flatM = 0, upSec = 0, downSec = 0;

  double get totalSec => flatSec + upSec + downSec;

  // 평지에서 이 기어로 탄 평균 속도 (km/h)
  double? get flatKmh => flatSec > 0 ? flatM / flatSec * 3.6 : null;
}

class GearMap {
  GearMap({
    required this.fronts,
    required this.rears,
    this.circumferenceM = defaultCircumference,
    Map<(int, int), GearComboUse>? use,
  }) : use = use ?? {};

  // 700×28c 둘레. 휠 크기를 모를 때 기본값
  static const defaultCircumference = 2.136;
  static const targetRpm = 85;
  static const lowRpm = 75;

  // 큰 것부터: [50, 34], [34, 30, 27, ... 11]
  final List<int> fronts;
  final List<int> rears;
  final double circumferenceM;
  final Map<(int, int), GearComboUse> use;

  // 카세트 표기만 있고 기록에 없는 톱니를 채우는 흔한 구성 (톱니 수 오름차순)
  static const _knownCassettes = <String, List<int>>{
    '12:11-34': [11, 12, 13, 14, 15, 17, 19, 21, 24, 27, 30, 34],
    '12:11-30': [11, 12, 13, 14, 15, 16, 17, 19, 21, 24, 27, 30],
    '12:10-36': [10, 11, 12, 13, 15, 17, 19, 21, 24, 28, 32, 36],
    '12:10-33': [10, 11, 12, 13, 14, 15, 17, 19, 21, 24, 28, 33],
    '11:11-28': [11, 12, 13, 14, 15, 17, 19, 21, 23, 25, 28],
    '11:11-32': [11, 12, 13, 14, 16, 18, 20, 22, 25, 28, 32],
    '11:11-34': [11, 13, 15, 17, 19, 21, 23, 25, 27, 30, 34],
    '8:11-28': [11, 13, 15, 17, 19, 21, 24, 28],
    '8:11-32': [11, 13, 15, 18, 21, 24, 28, 32],
  };

  // '11-34T' → (11, 34)
  static (int, int)? parseCassette(String? label) {
    final m = RegExp(r'(\d+)\s*[-~]\s*(\d+)').firstMatch(label ?? '');
    if (m == null) return null;
    final a = int.parse(m.group(1)!), b = int.parse(m.group(2)!);
    return (math.min(a, b), math.max(a, b));
  }

  // 사양 + 실제 기록으로 만든다. 체인링이나 카세트를 알 수 없으면 null
  static GearMap? of(Bike bike, List<GearUsage> usage) {
    final total = usage.fold<double>(0, (s, g) => s + g.durationSec);
    bool seen(double sec) => total > 0 && sec / total >= 0.005; // 0.5% 미만은 잡음

    final frontSec = <int, double>{};
    final rearSec = <int, double>{};
    for (final g in usage) {
      if (g.front <= 0 || g.rear <= 0) continue;
      frontSec[g.front] = (frontSec[g.front] ?? 0) + g.durationSec;
      rearSec[g.rear] = (rearSec[g.rear] ?? 0) + g.durationSec;
    }

    final fronts = <int>{
      ?bike.chainringOuter,
      ?bike.chainringInner,
      if (bike.chainringOuter == null && bike.chainringInner == null)
        for (final e in frontSec.entries)
          if (seen(e.value)) e.key,
    }.toList()..sort((a, b) => b.compareTo(a));

    final range = parseCassette(bike.cassetteLabel);
    final rearSet = <int>{
      for (final e in rearSec.entries)
        if (range == null ? seen(e.value) : e.key >= range.$1 && e.key <= range.$2) e.key,
    };
    if (range != null) {
      final known = _knownCassettes['${bike.speeds}:${range.$1}-${range.$2}'];
      if (known != null) {
        rearSet.addAll(known);
      } else {
        rearSet.addAll([range.$1, range.$2]);
      }
    }
    final rears = rearSet.toList()..sort((a, b) => b.compareTo(a));
    if (fronts.isEmpty || rears.length < 2) return null;

    final use = <(int, int), GearComboUse>{};
    for (final g in usage) {
      final u = use.putIfAbsent((g.front, g.rear), GearComboUse.new);
      switch (g.terrain) {
        case 'UPHILL':
          u.upSec += g.durationSec;
        case 'DOWNHILL':
          u.downSec += g.durationSec;
        default:
          u.flatSec += g.durationSec;
          u.flatM += g.distanceM;
      }
    }
    return GearMap(fronts: fronts, rears: rears, use: use);
  }

  double ratio(int front, int rear) => front / rear;

  // 이 기어 · 속도에서의 케이던스
  double rpm(int front, int rear, double kmh) =>
      kmh / 3.6 / (ratio(front, rear) * circumferenceM) * 60;

  // 이 기어를 rpm 으로 돌릴 때 속도
  double kmhAt(int front, int rear, [num rpm = targetRpm]) =>
      rpm * ratio(front, rear) * circumferenceM * 60 / 1000;

  // 가민 · Di2 기어 번호: 앞은 작은 체인링이 1, 뒤는 큰 톱니(가벼운 쪽)가 1
  int frontPosition(int front) => fronts.length - fronts.indexOf(front);
  int rearPosition(int rear) => rears.indexOf(rear) + 1;

  // 크로스 체인: 작은 체인링 + 가장 작은 톱니 2장, 큰 체인링 + 가장 큰 톱니 2장 (샵 미캐닉 기준)
  bool isCross(int front, int rear) {
    if (fronts.length < 2) return false;
    final i = rears.indexOf(rear);
    if (front == fronts.last) return i >= rears.length - 2;
    if (front == fronts.first) return i < 2;
    return false;
  }

  GearZone zone(int front, int rear) {
    if (isCross(front, rear)) return GearZone.avoid;
    final v = kmhAt(front, rear);
    if (v < 13) return GearZone.climb;
    if (v < 19) return GearZone.hill;
    if (v < 24) return GearZone.cruise;
    if (v < 30) return GearZone.fast;
    if (v < 34) return GearZone.tail;
    return GearZone.down;
  }

  // 상황별 대표 속도에 85~90rpm 에 가장 가까운 기어 (크로스 체인 제외).
  // prefer 체인링으로 78~98rpm 이 나오면 그쪽을 쓰고, 안 되면 (급경사 등) 전체에서 고름
  (int, int) bestFor(double kmh, {int? prefer}) {
    if (prefer != null && fronts.contains(prefer)) {
      final p = _best(kmh, [prefer]);
      final r = rpm(p.$1, p.$2, kmh);
      if (r >= 78 && r <= 98) return p;
    }
    return _best(kmh, fronts);
  }

  (int, int) _best(double kmh, List<int> rings) {
    (int, int)? best;
    double bestD = double.infinity;
    for (final f in rings) {
      for (final r in rears) {
        if (isCross(f, r)) continue;
        final d = (rpm(f, r, kmh) - 88).abs();
        if (d < bestD) {
          bestD = d;
          best = (f, r);
        }
      }
    }
    return best ?? (fronts.last, rears.first);
  }

  double get flatSec => use.values.fold(0, (s, u) => s + u.flatSec);

  // 평지에서 더 많이 쓴 체인링 (기록이 없으면 큰 체인링)
  int get flatFront {
    final byFront = <int, double>{};
    for (final e in use.entries) {
      if (fronts.contains(e.key.$1)) byFront[e.key.$1] = (byFront[e.key.$1] ?? 0) + e.value.flatSec;
    }
    if (byFront.values.every((v) => v <= 0)) return fronts.first;
    return byFront.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  // 이 체인링으로 평지(85rpm 에 19~30km/h)를 탈 톱니 범위: (가벼운 톱니, 무거운 톱니, 느린 속도, 빠른 속도)
  (int, int, double, double)? flatRange(int front) {
    final cogs = [
      for (final r in rears)
        if (!isCross(front, r) && kmhAt(front, r) >= 19 && kmhAt(front, r) <= 30) r,
    ];
    if (cogs.isEmpty) return null;
    return (cogs.first, cogs.last, kmhAt(front, cogs.first), kmhAt(front, cogs.last));
  }

  // 평지에서 75rpm 미만이 되는 기어로 탄 시간 비율 (내리막 기어는 타력이 섞여서 뺌)
  double? get flatLowShare {
    double low = 0, all = 0;
    for (final e in use.entries) {
      final (f, r) = e.key;
      final v = e.value.flatKmh;
      if (v == null || !fronts.contains(f) || !rears.contains(r)) continue;
      if (zone(f, r) == GearZone.down) continue;
      all += e.value.flatSec;
      if (rpm(f, r, v) < lowRpm) low += e.value.flatSec;
    }
    return all >= 3600 ? low / all : null;
  }

  // 평지에서 많이 쓴 조합 (시간순)
  List<((int, int), GearComboUse)> topFlat([int n = 5]) {
    final list = [
      for (final e in use.entries)
        if (e.value.flatSec > 0 && fronts.contains(e.key.$1) && rears.contains(e.key.$2)) (e.key, e.value),
    ]..sort((a, b) => b.$2.flatSec.compareTo(a.$2.flatSec));
    return list.take(n).toList();
  }
}

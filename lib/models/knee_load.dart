// 무릎 부하 (GET /api/activity/{id}/analytics 의 kneeLoad).
// 서버가 1초 시계열로 파워존별 케이던스 · 사분면(페달 힘 × 페달 속도)을 계산해 줌
class ZoneCadence {
  const ZoneCadence({
    required this.zone,
    required this.name,
    required this.seconds,
    this.avgCadence,
    this.lowCadencePct,
  });

  final String zone; // Z1..Z7
  final String name;
  final int seconds;
  final int? avgCadence;
  final double? lowCadencePct; // 이 존에서 저케이던스였던 비율

  factory ZoneCadence.fromJson(Map<String, dynamic> j) => ZoneCadence(
    zone: j['zone'] as String? ?? '',
    name: j['name'] as String? ?? '',
    seconds: (j['seconds'] as num?)?.toInt() ?? 0,
    avgCadence: (j['avgCadence'] as num?)?.toInt(),
    lowCadencePct: (j['lowCadencePct'] as num?)?.toDouble(),
  );
}

class KneeLoad {
  const KneeLoad({
    required this.crankMm,
    required this.crankFromFit,
    required this.refCadence,
    required this.lowCadence,
    required this.pedalingSec,
    required this.avgCadence,
    required this.avgTorqueNm,
    required this.lowCadencePct,
    required this.grindWatts,
    required this.grindSec,
    required this.grindPct,
    required this.byZone,
    required this.quadrantPct,
  });

  final double crankMm;
  final bool crankFromFit;
  final int refCadence; // 사분면 기준 케이던스 (85)
  final int lowCadence; // 저케이던스 기준 (70)
  final int pedalingSec;
  final int avgCadence;
  final double avgTorqueNm;
  final double lowCadencePct;
  final int grindWatts; // 이 파워 이상을 저케이던스로 = 누르기
  final int grindSec;
  final double grindPct;
  final List<ZoneCadence> byZone;
  final List<double> quadrantPct; // Q1..Q4

  static const minPedalingSec = 600;

  // 페달링이 10분 미만이면 판단할 게 없어 null
  static KneeLoad? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final pedaling = (json['pedalingSec'] as num?)?.toInt() ?? 0;
    if (pedaling < minPedalingSec) return null;
    final q = <double>[0, 0, 0, 0];
    for (final e in json['quadrants'] as List? ?? const []) {
      if (e is! Map) continue;
      final i = switch (e['quadrant']) { 'Q1' => 0, 'Q2' => 1, 'Q3' => 2, 'Q4' => 3, _ => -1 };
      if (i >= 0) q[i] = (e['percent'] as num?)?.toDouble() ?? 0;
    }
    return KneeLoad(
      crankMm: (json['crankMm'] as num?)?.toDouble() ?? 172.5,
      crankFromFit: json['crankFromFit'] == true,
      refCadence: (json['refCadence'] as num?)?.toInt() ?? 85,
      lowCadence: (json['lowCadence'] as num?)?.toInt() ?? 70,
      pedalingSec: pedaling,
      avgCadence: (json['avgCadence'] as num?)?.toInt() ?? 0,
      avgTorqueNm: (json['avgTorqueNm'] as num?)?.toDouble() ?? 0,
      lowCadencePct: (json['lowCadencePct'] as num?)?.toDouble() ?? 0,
      grindWatts: (json['grindWatts'] as num?)?.toInt() ?? 0,
      grindSec: (json['grindSec'] as num?)?.toInt() ?? 0,
      grindPct: (json['grindPct'] as num?)?.toDouble() ?? 0,
      byZone: [
        for (final z in json['byZone'] as List? ?? const [])
          if (z is Map<String, dynamic>) ZoneCadence.fromJson(z),
      ],
      quadrantPct: q,
    );
  }

  String get crankLabel =>
      crankMm == crankMm.roundToDouble() ? '${crankMm.toInt()}' : '$crankMm';

  // 1분 이상 탄 존만
  List<ZoneCadence> get shownZones =>
      byZone.where((z) => z.seconds >= 60 && z.avgCadence != null).toList();

  // 0 좋음 · 1 주의 · 2 많음
  int get level => grindPct < 5
      ? 0
      : grindPct < 15
      ? 1
      : 2;

  String get verdict => const ['무릎 부담 낮음', '누르기 조금 있음', '누르기 많음'][level];

  List<String> get advice {
    final out = <String>[];
    if (level == 2) {
      out.add('무거운 기어로 누른 시간이 많아요. 오르막에서 한 단 가볍게 넣고 80rpm 아래로 떨어지지 않게 해 보세요.');
    } else if (level == 1) {
      out.add('오르막에서 저케이던스로 누른 구간이 조금 있어요. 장거리 후반엔 이게 무릎 통증으로 이어지기 쉬워요.');
    }
    final z2 = byZone.where((z) => z.zone == 'Z2' && z.seconds >= minPedalingSec).firstOrNull;
    if (z2?.avgCadence case final c? when c < 80) {
      out.add('지구력 구간 평균 케이던스가 ${c}rpm 이에요. 장거리 기본 페이스는 85~90rpm 으로 가볍게 돌리는 게 무릎에 덜 부담돼요.');
    }
    if (out.isEmpty) out.add('세게 밟을 때도 케이던스를 잘 유지했어요. 지금처럼 가볍게 돌리세요.');
    if (!crankFromFit) {
      out.add('크랭크 길이는 기본값 ${crankLabel}mm 로 계산했어요. 피팅 기록에 크랭크를 넣으면 더 정확해져요.');
    }
    return out;
  }
}

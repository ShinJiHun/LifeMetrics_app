import 'package:flutter/material.dart';

import '../../../models/knee_load.dart';

// 라이딩 상세 > 무릎 부하: 저케이던스 누르기, 파워존별 케이던스, 사분면
class RideKneeCard extends StatelessWidget {
  const RideKneeCard({super.key, required this.knee, required this.color});

  final KneeLoad knee;
  final Color color;

  static const _levelColors = [Color(0xFF34D399), Color(0xFFFACC15), Color(0xFFF87171)];

  @override
  Widget build(BuildContext context) {
    final k = knee;
    final muted = Colors.white.withValues(alpha: 0.55);
    final verdictColor = _levelColors[k.level];
    final zones = k.shownZones;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '무릎 부하',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: verdictColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  k.verdict,
                  style: TextStyle(color: verdictColor, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '누르기 = ${k.lowCadence}rpm 미만으로 ${k.grindWatts}W(FTP 75%) 이상 밟은 시간',
            style: TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _Num(label: '평균 케이던스', value: '${k.avgCadence}rpm'),
              _Num(
                label: '누르기',
                value: '${(k.grindSec / 60).round()}분 (${k.grindPct.round()}%)',
              ),
              _Num(label: '평균 토크', value: '${k.avgTorqueNm.toStringAsFixed(1)}Nm'),
            ],
          ),
          if (zones.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('파워존별 케이던스', style: TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 6),
            for (final z in zones) _ZoneRow(zone: z, refCadence: k.refCadence, color: color),
          ],
          const SizedBox(height: 16),
          Text('사분면 (기준: FTP 를 ${k.refCadence}rpm 으로 낼 때)', style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 6),
          _Quadrants(pct: k.quadrantPct, color: color),
          const SizedBox(height: 12),
          for (final a in k.advice)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('· $a', style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

class _Num extends StatelessWidget {
  const _Num({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 11)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

// Z2 지구력 | 막대(50~110rpm 범위, 흰 선이 기준 케이던스) | 87rpm · 저케 12%
class _ZoneRow extends StatelessWidget {
  const _ZoneRow({required this.zone, required this.refCadence, required this.color});

  final ZoneCadence zone;
  final int refCadence;
  final Color color;

  static const _lo = 50.0, _hi = 110.0;

  @override
  Widget build(BuildContext context) {
    final cad = zone.avgCadence!;
    final frac = ((cad - _lo) / (_hi - _lo)).clamp(0.0, 1.0);
    final refFrac = ((refCadence - _lo) / (_hi - _lo)).clamp(0.0, 1.0);
    final low = zone.lowCadencePct ?? 0;
    final barColor = cad < 75 ? const Color(0xFFF87171) : cad < 80 ? const Color(0xFFFACC15) : color;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text('${zone.zone} ${zone.name}', style: const TextStyle(fontSize: 12)),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => SizedBox(
                height: 10,
                child: Stack(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    Container(
                      width: c.maxWidth * frac,
                      decoration: BoxDecoration(color: barColor, borderRadius: BorderRadius.circular(5)),
                    ),
                    Positioned(
                      left: c.maxWidth * refFrac - 1,
                      top: 0,
                      bottom: 0,
                      child: Container(width: 2, color: Colors.white.withValues(alpha: 0.6)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            width: 108,
            child: Text(
              '${cad}rpm${low >= 1 ? ' · 저케 ${low.round()}%' : ''}',
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

// 위: 힘 큼, 오른쪽: 속도 빠름. Q2(힘 큼·느림)가 무릎 부담
class _Quadrants extends StatelessWidget {
  const _Quadrants({required this.pct, required this.color});

  final List<double> pct;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget cell(int i, String label, {bool warn = false}) => Expanded(
      child: Container(
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        decoration: BoxDecoration(
          color: (warn ? const Color(0xFFF87171) : color).withValues(alpha: 0.08 + pct[i] / 100 * 0.5),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 11)),
            Text('${pct[i].round()}%', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
    return Column(
      children: [
        Row(children: [cell(1, 'Q2 세게 · 느리게', warn: true), cell(0, 'Q1 세게 · 빠르게')]),
        Row(children: [cell(2, 'Q3 가볍게 · 느리게'), cell(3, 'Q4 가볍게 · 빠르게')]),
      ],
    );
  }
}

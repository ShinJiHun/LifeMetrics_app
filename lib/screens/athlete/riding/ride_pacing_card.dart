import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../models/ride_pacing.dart';
import '../../../utils/format.dart';

// 라이딩 상세 > 페이싱 점검: 초반 2시간 상한(FTP 67%) 대비, 시간대별 평균 파워 막대
class RidePacingCard extends StatelessWidget {
  const RidePacingCard({super.key, required this.report, required this.color});

  final PacingReport report;
  final Color color;

  static const _over = Color(0xFFF87171);
  static const _good = Color(0xFF34D399);
  static const _warn = Color(0xFFFACC15);

  @override
  Widget build(BuildContext context) {
    final r = report;
    final muted = Colors.white.withValues(alpha: 0.55);
    final verdictColor = r.first2hOverPct < 10
        ? _good
        : r.first2hOverPct < 25
        ? _warn
        : _over;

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
                  '페이싱 점검',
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
                  r.verdict,
                  style: TextStyle(
                    color: verdictColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '초반 상한 ${r.cap}W (FTP ${r.ftp}W 의 67%)',
            style: TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _Num(label: '첫 2시간 평균', value: '${r.first2hAvg.round()}W'),
              _Num(
                label: '상한 넘은 시간',
                value: '${(r.first2hOverSec / 60).round()}분 (${r.first2hOverPct.round()}%)',
              ),
              _Num(
                label: '후반 파워',
                value: r.fadePct == null
                    ? '-'
                    : '${r.fadePct! > 0 ? '+' : ''}${formatNum(r.fadePct!)}%',
              ),
            ],
          ),
          if (r.hours.length >= 2) ...[
            const SizedBox(height: 16),
            SizedBox(height: 150, child: _HourBars(report: r, color: color)),
            const SizedBox(height: 6),
            Text(
              '주행 시간대별 평균 파워 · 점선이 초반 상한 · 빨간 막대는 첫 2시간에 상한을 넘은 시간대',
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            '멈춘 시간은 빼고, 페달을 안 돌린 시간(0W)은 넣어 계산했어요. 구간 평균이라 짧은 오르막 순간 파워는 묻혀요.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11),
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
        Text(
          label,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 11),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

class _HourBars extends StatelessWidget {
  const _HourBars({required this.report, required this.color});

  final PacingReport report;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final top = math.max(r.cap * 1.25, r.hours.map((h) => h.avgPower).reduce(math.max) * 1.1);
    const muted = Color(0x99FFFFFF);
    return BarChart(
      BarChartData(
        maxY: top,
        minY: 0,
        borderData: FlBorderData(show: false),
        gridData: const FlGridData(show: false),
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            HorizontalLine(
              y: r.cap.toDouble(),
              color: RidePacingCard._over.withValues(alpha: 0.7),
              strokeWidth: 1.5,
              dashArray: const [5, 4],
            ),
          ],
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 34,
              interval: 50,
              getTitlesWidget: (v, meta) => SideTitleWidget(
                meta: meta,
                child: Text('${v.round()}', style: const TextStyle(color: muted, fontSize: 10)),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 20,
              getTitlesWidget: (v, meta) {
                final h = v.round();
                // 시간이 많으면 몇 시간 간격으로만
                final step = (r.hours.length / 8).ceil();
                if (h % step != 1 && step > 1) return const SizedBox.shrink();
                return SideTitleWidget(
                  meta: meta,
                  child: Text('${h}h', style: const TextStyle(color: muted, fontSize: 10)),
                );
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => const Color(0xFF34305A),
            getTooltipItem: (group, _, rod, _) {
              // 긴 휴식으로 빠진 시간대가 있을 수 있어 번호로 찾음
              final h = r.hours.firstWhere((h) => h.hour == group.x);
              return BarTooltipItem(
                '${h.hour}시간째\n',
                const TextStyle(color: muted, fontSize: 11),
                children: [
                  TextSpan(
                    text: '${h.avgPower.round()}W'
                        '${h.avgHr != null ? ' · ♥${h.avgHr!.round()}' : ''}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        barGroups: [
          for (final h in r.hours)
            BarChartGroupData(
              x: h.hour,
              barRods: [
                BarChartRodData(
                  toY: h.avgPower,
                  width: math.max(4, 180 / r.hours.length),
                  borderRadius: BorderRadius.circular(3),
                  color: h.hour <= 2 && h.avgPower > r.cap
                      ? RidePacingCard._over
                      : color,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

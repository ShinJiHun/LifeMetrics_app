import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../models/power_profile.dart';
import '../../../models/training_load.dart';
import '../../../utils/format.dart';

const _surface = Color(0xFF211E36);
const _muted = Color(0x99FFFFFF);
const _tooltip = Color(0xFF34305A);
const recentColor = Color(0xFFFF9F43);
const hrColor = Color(0xFFEF5D6F);
const ctlColor = Color(0xFF4DA3FF);
const atlColor = Color(0xFFE94F9B);
const tsbColor = Color(0xFFFFD166);

// 값 범위를 1 · 2 · 5 단위 눈금 4칸 안팎으로
({double min, double max, double step}) _niceRange(
  double lo,
  double hi, {
  bool padBelow = true,
}) {
  final raw = math.max(hi - lo, 1.0) / 4;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final step = [1, 2, 5, 10].map((m) => m * mag).firstWhere((s) => s >= raw);
  final min = (lo / step).floor() * step - (padBelow ? step : 0);
  return (min: min, max: (hi / step).ceil() * step + step, step: step);
}

FlGridData _grid(double step) => FlGridData(
  drawVerticalLine: false,
  horizontalInterval: step,
  getDrawingHorizontalLine: (_) =>
      FlLine(color: Colors.white.withValues(alpha: 0.06), strokeWidth: 1),
);

SideTitles _axis(double step, String Function(double) text, {double size = 40}) =>
    SideTitles(
      showTitles: true,
      reservedSize: size,
      interval: step,
      minIncluded: false,
      maxIncluded: false,
      getTitlesWidget: (value, meta) => SideTitleWidget(
        meta: meta,
        child: Text(
          text(value),
          style: const TextStyle(color: _muted, fontSize: 11),
        ),
      ),
    );

Widget _bottomLabel(TitleMeta meta, String text) => SideTitleWidget(
  meta: meta,
  fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
  child: Text(text, style: const TextStyle(color: _muted, fontSize: 11)),
);

FlDotData _dots(Color color, {double radius = 3}) => FlDotData(
  getDotPainter: (_, _, _, _) => FlDotCirclePainter(
    radius: radius,
    color: color,
    strokeWidth: 1.5,
    strokeColor: _surface,
  ),
);

LineTouchTooltipData _tooltipData(
  List<LineTooltipItem?> Function(List<LineBarSpot>) items,
) => LineTouchTooltipData(
  getTooltipColor: (_) => _tooltip,
  tooltipBorderRadius: BorderRadius.circular(10),
  fitInsideHorizontally: true,
  fitInsideVertically: true,
  getTooltipItems: items,
);

// 파워 커브: 시간별 최고 평균 파워 (전체 · 최근 90일). x 는 점 순서라 짧은 구간도 넓게 보임
class PowerCurveChart extends StatelessWidget {
  const PowerCurveChart({
    super.key,
    required this.curve,
    required this.color,
    this.perKg = false,
    this.weightKg = 0,
  });

  final List<CurvePoint> curve;
  final Color color;
  final bool perKg; // W/kg 로 보기
  final double weightKg; // 현재 체중 (최근 90일 선의 W/kg)

  // 아래 축에 이름을 붙일 시간
  static const _ticks = {5, 60, 300, 1200, 3600, 18000};

  // 전체 최고는 서버가 그 기록을 낸 날 체중으로 나눈 wkg, 최근 90일은 현재 체중으로
  double _best(CurvePoint c) => perKg ? c.wkg : c.watts.toDouble();

  double _recent(CurvePoint c) => perKg && weightKg > 0
      ? c.recentWatts / weightKg
      : c.recentWatts.toDouble();

  String _fmt(double v) => perKg ? v.toStringAsFixed(1) : '${v.round()}';

  @override
  Widget build(BuildContext context) {
    final values = [
      for (final c in curve) ...[
        _best(c),
        if (c.recentWatts > 0) _recent(c),
      ],
    ];
    final r = _niceRange(values.reduce(math.min), values.reduce(math.max));
    final unit = perKg ? 'W/kg' : 'W';

    return LineChart(
      LineChartData(
        minX: -0.3,
        maxX: curve.length - 0.7,
        minY: math.max(0, r.min),
        maxY: r.max,
        gridData: _grid(r.step),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(sideTitles: _axis(r.step, _fmt)),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final i = value.round();
                if ((value - i).abs() > 0.01 || i < 0 || i >= curve.length) {
                  return const SizedBox.shrink();
                }
                return _ticks.contains(curve[i].seconds)
                    ? _bottomLabel(meta, curve[i].label)
                    : const SizedBox.shrink();
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchSpotThreshold: 24,
          touchTooltipData: _tooltipData(
            (spots) => [
              for (final (k, s) in spots.indexed)
                LineTooltipItem(
                  k == 0 ? '${curve[s.x.round()].label}\n' : '',
                  const TextStyle(color: _muted, fontSize: 11),
                  children: [
                    TextSpan(
                      text:
                          '${s.barIndex == 0 ? '전체' : '90일'} ${_fmt(s.y)}$unit',
                      style: TextStyle(
                        color: s.barIndex == 0 ? Colors.white : recentColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (final (i, c) in curve.indexed)
                FlSpot(i.toDouble(), _best(c)),
            ],
            color: color,
            barWidth: 2.5,
            isCurved: true,
            preventCurveOverShooting: true,
            dotData: _dots(color),
            belowBarData: BarAreaData(
              show: true,
              color: color.withValues(alpha: 0.12),
            ),
          ),
          LineChartBarData(
            spots: [
              for (final (i, c) in curve.indexed)
                c.recentWatts > 0
                    ? FlSpot(i.toDouble(), _recent(c))
                    : FlSpot.nullSpot,
            ],
            color: recentColor,
            barWidth: 2,
            isCurved: true,
            preventCurveOverShooting: true,
            dashArray: const [5, 4],
            dotData: _dots(recentColor, radius: 2),
          ),
        ],
      ),
    );
  }
}

// 장거리 라이딩 시간대별 평균 파워(왼쪽 축)와 심박(오른쪽 축).
// fl_chart 는 축이 하나라 심박을 파워 범위로 옮겨 그리고 오른쪽 눈금만 심박으로 표시
class HourlyPowerChart extends StatelessWidget {
  const HourlyPowerChart({super.key, required this.ride, required this.color});

  final LongRide ride;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final hours = ride.hourly;
    final powers = [for (final h in hours) h.power.toDouble()];
    final r = _niceRange(powers.reduce(math.min), powers.reduce(math.max));
    final hrs = [for (final h in hours) ?h.hr];
    final hrLo = hrs.isEmpty ? 0 : hrs.reduce(math.min) - 5;
    final hrHi = hrs.isEmpty ? 1 : hrs.reduce(math.max) + 5;
    double toY(num hr) => r.min + (hr - hrLo) / (hrHi - hrLo) * (r.max - r.min);
    double toHr(double y) => hrLo + (y - r.min) / (r.max - r.min) * (hrHi - hrLo);

    return LineChart(
      LineChartData(
        minX: hours.first.hour - 0.3,
        maxX: hours.last.hour + 0.3,
        minY: r.min,
        maxY: r.max,
        gridData: _grid(r.step),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          leftTitles: AxisTitles(sideTitles: _axis(r.step, (v) => '${v.round()}')),
          rightTitles: AxisTitles(
            sideTitles: hrs.isEmpty
                ? const SideTitles()
                : _axis(r.step, (v) => '${toHr(v).round()}', size: 34),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final h = value.round();
                if ((value - h).abs() > 0.01) return const SizedBox.shrink();
                return _bottomLabel(meta, '${h}h');
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchSpotThreshold: 24,
          touchTooltipData: _tooltipData(
            (spots) => [
              for (final (k, s) in spots.indexed)
                LineTooltipItem(
                  k == 0 ? '${s.x.round()}시간째\n' : '',
                  const TextStyle(color: _muted, fontSize: 11),
                  children: [
                    TextSpan(
                      text: s.barIndex == 0
                          ? '${s.y.round()}W'
                          : '${toHr(s.y).round()}bpm',
                      style: TextStyle(
                        color: s.barIndex == 0 ? Colors.white : hrColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (final h in hours)
                FlSpot(h.hour.toDouble(), h.power.toDouble()),
            ],
            color: color,
            barWidth: 2.5,
            dotData: _dots(color),
          ),
          if (hrs.isNotEmpty)
            LineChartBarData(
              spots: [
                for (final h in hours)
                  h.hr == null
                      ? FlSpot.nullSpot
                      : FlSpot(h.hour.toDouble(), toY(h.hr!)),
              ],
              color: hrColor,
              barWidth: 2,
              dotData: _dots(hrColor, radius: 2),
            ),
        ],
      ),
    );
  }
}

// 체력(CTL) · 피로(ATL) · 컨디션(TSB) 추이
class TrainingLoadChart extends StatelessWidget {
  const TrainingLoadChart({super.key, required this.days});

  final List<LoadDay> days; // 날짜 오름차순

  @override
  Widget build(BuildContext context) {
    final values = [
      for (final d in days) ...[d.ctl, d.atl, d.tsb],
    ];
    final r = _niceRange(values.reduce(math.min), values.reduce(math.max));
    final last = days.length - 1;
    final mid = last ~/ 2;

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: last.toDouble(),
        minY: r.min,
        maxY: r.max,
        gridData: _grid(r.step),
        borderData: FlBorderData(show: false),
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            HorizontalLine(
              y: 0,
              color: Colors.white.withValues(alpha: 0.2),
              strokeWidth: 1,
            ),
          ],
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: _axis(r.step, (v) => '${v.round()}', size: 34),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final i = value.round();
                if ((value - i).abs() > 0.01 ||
                    (i != 0 && i != mid && i != last)) {
                  return const SizedBox.shrink();
                }
                return _bottomLabel(meta, formatShortDate(days[i].day));
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: _tooltipData(
            (spots) => [
              for (final (k, s) in spots.indexed)
                LineTooltipItem(
                  k == 0 ? '${formatDate(days[s.x.round()].day)}\n' : '',
                  const TextStyle(color: _muted, fontSize: 11),
                  children: [
                    TextSpan(
                      text:
                          '${const ['체력', '피로', '컨디션'][s.barIndex]} ${s.y.round()}',
                      style: TextStyle(
                        color: const [ctlColor, atlColor, tsbColor][s.barIndex],
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        lineBarsData: [
          for (final (color, pick) in [
            (ctlColor, (LoadDay d) => d.ctl),
            (atlColor, (LoadDay d) => d.atl),
            (tsbColor, (LoadDay d) => d.tsb),
          ])
            LineChartBarData(
              spots: [
                for (final (i, d) in days.indexed)
                  FlSpot(i.toDouble(), pick(d)),
              ],
              color: color,
              barWidth: color == ctlColor ? 2.5 : 1.8,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: color == ctlColor,
                color: ctlColor.withValues(alpha: 0.12),
              ),
            ),
        ],
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../models/ride_trend.dart';
import '../../../services/api_client.dart';
import '../../../services/athlete_coach_api.dart';
import '../../../widgets/admin_login_dialog.dart';
import '../../../utils/format.dart';

// 라이딩 분석 > 동계 추이: 최근 4주 vs 그 전 4주, 주별 EF · 케이던스 · 누르기, 장거리 심박 드리프트
class RideTrendTab extends StatefulWidget {
  const RideTrendTab({
    super.key,
    required this.load,
    required this.today,
    required this.color,
    required this.onOpenRide,
    this.loadBikeNames,
    this.coachApi,
  });

  final AthleteCoachApi? coachApi; // AI 코치 해석 (관리자 로그인 필요)

  final Future<RideTrend> Function() load;
  // 자전거 id → 이름 (칩 이름). 없거나 실패하면 '자전거 N'
  final Future<Map<int, String>> Function()? loadBikeNames;
  final DateTime today;
  final Color color;
  final void Function(int id, DateTime? date, String? name) onOpenRide;

  @override
  State<RideTrendTab> createState() => _RideTrendTabState();
}

class _RideTrendTabState extends State<RideTrendTab> with AutomaticKeepAliveClientMixin {
  late Future<RideTrend> _trend = widget.load();
  Map<int, String> _bikeNames = const {};
  int? _bike; // 고른 자전거 id, null 이면 전체
  late final AthleteCoachApi _coach = widget.coachApi ?? AthleteCoachApi();
  final Map<int?, String> _coachReplies = {}; // 자전거별 AI 해석 (null = 전체)
  bool _asking = false;

  Future<void> _askCoach(RideTrend t, int? bike) async {
    if (_asking) return;
    setState(() => _asking = true);
    final question = CoachMessage(
      fromUser: true,
      text: t.coachPrompt(bikeNames: _bikeNames, bikeName: bike == null ? null : _bikeNames[bike] ?? '자전거 $bike'),
    );
    try {
      CoachReply reply;
      try {
        reply = await _coach.ask([question]);
      } on AdminRequiredException {
        if (!mounted || !await loginAdminWithDialog(context, _coach.loginAdmin)) {
          throw const ApiException('관리자 로그인이 필요해요');
        }
        reply = await _coach.ask([question]);
      }
      if (mounted) setState(() => _coachReplies[bike] = reply.message.text);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.loadBikeNames?.call().then(
      (names) {
        if (mounted) setState(() => _bikeNames = names);
      },
      onError: (Object _) {},
    );
  }

  static const _good = Color(0xFF34D399);
  static const _warn = Color(0xFFFACC15);
  static const _bad = Color(0xFFF87171);

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final muted = Colors.white.withValues(alpha: 0.55);
    return FutureBuilder<RideTrend>(
      future: _trend,
      builder: (context, snap) {
        if (snap.hasError) {
          final e = snap.error;
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(e is ApiException ? e.message : '추이를 불러오지 못했어요'),
                TextButton(
                  onPressed: () => setState(() => _trend = widget.load()),
                  child: const Text('다시 시도'),
                ),
              ],
            ),
          );
        }
        final all = snap.data;
        if (all == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                Text('라이딩마다 계산 중 (처음엔 오래 걸려요)', style: TextStyle(color: muted, fontSize: 12)),
              ],
            ),
          );
        }
        if (all.rides.isEmpty) {
          return const Center(child: Text('파워 · 심박이 있는 라이딩이 없어요'));
        }
        final bikes = all.bikeCounts;
        final bike = bikes.any((b) => b.$1 == _bike) ? _bike : null;
        final t = all.forBike(bike);
        final weeks = t.weeks();
        final shown = weeks.length > 26 ? weeks.sublist(weeks.length - 26) : weeks;
        final (now, before) = t.recentVsBefore(widget.today);
        final drifts = t.driftRides.reversed.take(8).toList();

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (bikes.length > 1) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (id, count) in [(null, all.rides.length), ...bikes])
                    ChoiceChip(
                      label: Text('${id == null ? '전체' : _bikeNames[id] ?? '자전거 $id'} $count'),
                      selected: bike == id,
                      onSelected: (_) => setState(() => _bike = id),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            _InsightCard(
              lines: t.insights(bikeNames: bike == null ? _bikeNames : const {}),
              reply: _coachReplies[bike],
              asking: _asking,
              color: widget.color,
              onAsk: () => _askCoach(t, bike),
            ),
            const SizedBox(height: 12),
            _Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('최근 4주 vs 그 전 4주', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('라이딩 ${now.rides}회 vs ${before.rides}회', style: TextStyle(color: muted, fontSize: 12)),
                  const SizedBox(height: 10),
                  _CompareRow(label: '효율 지수 (EF)', now: now.ef, before: before.ef, digits: 2, higherBetter: true),
                  _CompareRow(label: '심박 드리프트', now: now.drift, before: before.drift, unit: '%', digits: 1, higherBetter: false),
                  _CompareRow(label: '평균 케이던스', now: now.cadence, before: before.cadence, unit: 'rpm', higherBetter: true),
                  _CompareRow(label: '누르기 비율', now: now.grind, before: before.grind, unit: '%', digits: 1, higherBetter: false),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _ChartCard(
              title: '효율 지수 (주별)',
              note: 'NP ÷ 평균 심박. 같은 심박에 파워가 오르면 유산소 체력이 좋아진 거예요',
              weeks: shown,
              value: (w) => w.ef,
              color: widget.color,
              digits: 2,
            ),
            const SizedBox(height: 12),
            _ChartCard(
              title: '평균 케이던스 (주별)',
              note: '점선이 목표 85rpm',
              weeks: shown,
              value: (w) => w.cadence,
              color: widget.color,
              reference: 85,
            ),
            const SizedBox(height: 12),
            _ChartCard(
              title: '누르기 비율 (주별)',
              note: '70rpm 미만으로 FTP 75% 이상 밟은 시간. 점선 15% 아래가 목표',
              weeks: shown,
              value: (w) => w.grind,
              color: _bad,
              reference: 15,
              digits: 1,
              unit: '%',
            ),
            if (drifts.isNotEmpty) ...[
              const SizedBox(height: 12),
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('장거리 심박 드리프트', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(
                      '앞 절반보다 뒤 절반에 같은 심박으로 낸 파워가 얼마나 줄었는지. 5% 미만이면 지구력이 버틴 거예요',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    for (final r in drifts)
                      InkWell(
                        onTap: () => widget.onOpenRide(r.id, r.date, r.name),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 48,
                                child: Text('${r.date.month}/${r.date.day}', style: TextStyle(color: muted, fontSize: 12)),
                              ),
                              Expanded(
                                child: Text(
                                  '${r.name ?? '라이딩'} · ${formatNum(r.km)}km',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              _Chip(
                                text: r.driftSuspicious
                                    ? '측정 확인 ${r.driftPct!.toStringAsFixed(1)}%'
                                    : '${r.driftPct!.toStringAsFixed(1)}%',
                                color: r.driftSuspicious
                                    ? Colors.white.withValues(alpha: 0.5)
                                    : r.driftPct! < 5
                                    ? _good
                                    : r.driftPct! < 10
                                    ? _warn
                                    : _bad,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              '파워 · 심박이 있는 20분 이상 라이딩만 (따릉이 제외). 드리프트는 1시간 이상 라이딩만 계산하고, '
              '-5% 아래는 심박 센서 튐 같은 측정 문제로 보고 평균에서 빼요.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11),
            ),
          ],
        );
      },
    );
  }
}

// 한눈에 보기 (바로 계산한 해석) + AI 코치 해석 버튼 · 답
class _InsightCard extends StatelessWidget {
  const _InsightCard({
    required this.lines,
    required this.reply,
    required this.asking,
    required this.color,
    required this.onAsk,
  });

  final List<String> lines;
  final String? reply;
  final bool asking;
  final Color color;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final body = Colors.white.withValues(alpha: 0.85);
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('한눈에 보기', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('· $l', style: TextStyle(color: body, fontSize: 13, height: 1.4)),
            ),
          const SizedBox(height: 6),
          if (reply case final r?) ...[
            Row(
              children: [
                Icon(Icons.auto_awesome, color: color, size: 16),
                const SizedBox(width: 6),
                Text('AI 코치 해석', style: TextStyle(color: color, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 6),
            SelectableText(r, style: TextStyle(color: body, fontSize: 13, height: 1.5)),
          ] else
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: asking ? null : onAsk,
                style: OutlinedButton.styleFrom(
                  foregroundColor: color,
                  side: BorderSide(color: color.withValues(alpha: 0.6)),
                ),
                icon: asking
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_awesome, size: 18),
                label: Text(asking ? 'AI 코치가 보는 중 (1분쯤)' : 'AI 코치에게 해석 받기'),
              ),
            ),
        ],
      ),
    );
  }
}

class _CompareRow extends StatelessWidget {
  const _CompareRow({
    required this.label,
    required this.now,
    required this.before,
    required this.higherBetter,
    this.unit = '',
    this.digits = 0,
  });

  final String label;
  final double? now;
  final double? before;
  final bool higherBetter;
  final String unit;
  final int digits;

  String _f(double v) => v.toStringAsFixed(digits);

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final n = now, b = before;
    String? delta;
    Color? deltaColor;
    if (n != null && b != null) {
      final d = n - b;
      final shown = double.parse(_f(d.abs()));
      if (shown == 0) {
        delta = '변화 없음';
        deltaColor = muted;
      } else {
        delta = '${d > 0 ? '▲' : '▼'}${_f(d.abs())}';
        deltaColor = (d > 0) == higherBetter ? _RideTrendTabState._good : _RideTrendTabState._bad;
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: muted, fontSize: 13))),
          Text(
            n == null ? '-' : '${_f(n)}$unit',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          SizedBox(
            width: 84,
            child: Text(
              delta ?? '',
              textAlign: TextAlign.right,
              style: TextStyle(color: deltaColor, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.title,
    required this.note,
    required this.weeks,
    required this.value,
    required this.color,
    this.reference,
    this.digits = 0,
    this.unit = '',
  });

  final String title;
  final String note;
  final List<TrendWeek> weeks;
  final double? Function(TrendWeek) value;
  final Color color;
  final double? reference;
  final int digits;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final spots = [
      for (final (i, w) in weeks.indexed)
        if (value(w) case final v?) FlSpot(i.toDouble(), v),
    ];
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(note, style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 12),
          if (spots.length < 2)
            Text('주별 값이 2개 이상 쌓이면 그래프가 나와요', style: TextStyle(color: muted, fontSize: 12))
          else
            SizedBox(height: 150, child: _line(spots)),
        ],
      ),
    );
  }

  Widget _line(List<FlSpot> spots) {
    final ys = [for (final s in spots) s.y, ?reference];
    final lo = ys.reduce(math.min), hi = ys.reduce(math.max);
    final pad = math.max((hi - lo) * 0.15, digits == 2 ? 0.05 : 1.0);
    const muted = Color(0x99FFFFFF);
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (weeks.length - 1).toDouble(),
        minY: math.max(0, lo - pad),
        maxY: hi + pad,
        borderData: FlBorderData(show: false),
        gridData: const FlGridData(show: false),
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            if (reference case final r?)
              HorizontalLine(y: r, color: Colors.white.withValues(alpha: 0.4), strokeWidth: 1, dashArray: const [5, 4]),
          ],
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 36,
              getTitlesWidget: (v, meta) => v == meta.min || v == meta.max
                  ? const SizedBox.shrink()
                  : SideTitleWidget(
                      meta: meta,
                      child: Text(v.toStringAsFixed(digits), style: const TextStyle(color: muted, fontSize: 10)),
                    ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 20,
              interval: 1,
              getTitlesWidget: (v, meta) {
                final i = v.round();
                if ((v - i).abs() > 0.01 || i < 0 || i >= weeks.length) return const SizedBox.shrink();
                final d = weeks[i].start;
                final first = i == 0 || weeks[i - 1].start.month != d.month;
                if (!first) return const SizedBox.shrink();
                return SideTitleWidget(
                  meta: meta,
                  child: Text('${d.month}월', style: const TextStyle(color: muted, fontSize: 10)),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => const Color(0xFF34305A),
            getTooltipItems: (spots) => [
              for (final s in spots)
                LineTooltipItem(
                  '${weeks[s.x.round()].start.month}/${weeks[s.x.round()].start.day} 주\n',
                  const TextStyle(color: muted, fontSize: 11),
                  children: [
                    TextSpan(
                      text: '${s.y.toStringAsFixed(digits)}$unit · ${weeks[s.x.round()].rides}회',
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            color: color,
            barWidth: 2.5,
            dotData: const FlDotData(show: true),
            belowBarData: BarAreaData(show: true, color: color.withValues(alpha: 0.12)),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(8)),
    child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
}

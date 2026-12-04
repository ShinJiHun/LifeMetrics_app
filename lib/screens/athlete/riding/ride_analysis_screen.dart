import 'package:flutter/material.dart';

import '../../../models/athlete_section.dart';
import '../../../models/power_profile.dart';
import '../../../models/rando_goal.dart';
import '../../../models/rando_goal_prefs.dart';
import '../../../models/randonneuring.dart';
import '../../../models/ride.dart';
import '../../../models/training_goal.dart';
import '../../../models/training_load.dart';
import '../../../services/api_client.dart';
import '../../../services/bike_api.dart';
import '../../../services/power_api.dart';
import '../../../services/randonneuring_api.dart';
import '../../../services/ride_api.dart';
import '../../../services/ride_store.dart';
import '../../../utils/format.dart';
import '../../../widgets/status_message.dart';
import 'ride_analysis_charts.dart';
import 'ride_detail_screen.dart';
import 'ride_trend_tab.dart';
import 'winter_coach_screen.dart';

// 라이딩 기록 > 라이딩 분석: 라이덕처럼 가민 파워미터 기록으로 본 내 라이딩 능력
// - 파워 프로필: 라이더 성향 · FTP · 파워 커브 (서버 /api/power/profile)
// - 존 · 지구력: 파워 존 시간 분포 · 누적 일 이후 파워 · 장거리 시간별 파워/심박
// - 훈련 부하: 체력 · 피로 · 컨디션 (라이딩 목록으로 앱에서 계산)
// - 랜도너 목표: SR · PBP 목표 대회 기준치와 내 기록 비교
class RideAnalysisScreen extends StatefulWidget {
  const RideAnalysisScreen({
    super.key,
    this.powerApi,
    this.rideApi,
    this.randoApi,
    this.bikeApi,
    this.store,
    this.now,
  });

  final PowerApi? powerApi;
  final RideApi? rideApi;
  final RandonneuringApi? randoApi;
  final BikeApi? bikeApi; // 동계 추이 자전거 이름
  // 폰 캐시. 안 주면 앱 공용 캐시, 단 api 를 직접 주면(테스트) 캐시 없이 서버에서 바로
  final RideStore? store;
  final DateTime? now; // 테스트에서 '오늘' 고정용

  @override
  State<RideAnalysisScreen> createState() => _RideAnalysisScreenState();
}

// 훈련 부하 탭: 보여주는 기간과, 그 앞에 체력을 쌓아 올릴 기간
const _loadShownDays = 90;
const _loadWarmupDays = 120;

class _RideAnalysisScreenState extends State<RideAnalysisScreen> {
  static final _color = AthleteSection.riding.color;

  late final PowerApi _powerApi = widget.powerApi ?? PowerApi();
  late final RideApi _rideApi = widget.rideApi ?? RideApi();
  late final RandonneuringApi _randoApi = widget.randoApi ?? RandonneuringApi();
  late final DateTime _today = widget.now ?? DateTime.now();

  late final RideStore? _store =
      widget.store ??
      (widget.powerApi == null && widget.rideApi == null ? RideStore.shared : null);

  late Future<PowerProfile> _profile = _store == null
      ? _powerApi.fetchProfile()
      : _cachedProfile();
  Future<List<Ride>>? _rides;
  Future<List<RandoResult>>? _results;
  Future<_GoalData>? _goalData;
  bool _syncing = false; // 캐시를 서버와 맞추는 중

  void _retry() {
    setState(() {
      _profile = _store?.fetchProfile() ?? _powerApi.fetchProfile();
      _rides = null;
      _results = null;
      _goalData = null;
    });
    if (_store != null) _refresh(profileFresh: true);
  }

  // 캐시: 저장된 프로필로 바로 그리고, 뒤에서 서버와 맞춤. 저장된 게 없으면 서버에서 받아 저장
  Future<PowerProfile> _cachedProfile() async {
    final s = _store!;
    final cached = await s.cachedProfile();
    if (cached != null) {
      _refresh();
      return cached;
    }
    final p = await s.fetchProfile();
    _refresh(profileFresh: true);
    return p;
  }

  // 라이딩 목록을 서버와 맞추고, 새 라이딩이 들어왔거나 프로필이 오래됐으면 프로필도 다시 받아 화면 갱신.
  // 서버에 못 붙으면 저장된 기록 그대로 두고 알림만
  Future<void> _refresh({bool full = false, bool profileFresh = false}) async {
    final s = _store;
    if (s == null || _syncing) return;
    await Future<void>.value(); // build 중에 불려도 setState 는 그 뒤에
    if (!mounted) return;
    setState(() => _syncing = true);
    try {
      final r = await s.sync(full: full);
      final refetch =
          !profileFresh && (r.changed || full || await s.profileStale());
      final p = refetch ? await s.fetchProfile() : null;
      if (!mounted) return;
      setState(() {
        if (p != null) _profile = Future.value(p);
        if (r.changed || full) {
          _rides = null;
          _goalData = null;
        }
      });
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('저장된 기록으로 보여 줘요 (${e.message})')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  // 공식 기록은 못 받아도 나머지 비교는 보여 줌
  Future<List<RandoResult>> _loadResults() => _results ??= _randoApi
      .fetchResults()
      .catchError((Object _) => <RandoResult>[]);

  // 목표 탭: 라이딩 목록(체력 계산) · 공식 기록 · 폰에 저장한 목표 · 웹의 훈련 목표.
  // 라이딩 목록 말고는 실패해도 비운 채로 보여 줌
  Future<_GoalData> _loadGoalData() => _goalData ??= (() async => _GoalData(
    rides: await _loadRides(),
    results: await _loadResults(),
    prefs: await RandoGoalPrefs.load(),
    training: await _powerApi.fetchTrainingGoal().then<TrainingGoal?>(
      (g) => g,
      onError: (Object _) => null,
    ),
  ))();

  Future<List<Ride>> _loadRides() {
    final from = DateTime(
      _today.year,
      _today.month,
      _today.day - _loadShownDays - _loadWarmupDays,
    );
    return _rides ??=
        _store?.ridesOrSync(since: from) ?? _rideApi.fetchRidesSince(from);
  }

  void _openRide(int id, DateTime? date, String? name) {
    final d = date ?? _today;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RideDetailScreen(
          ride: Ride(id: id, startTime: d, name: name),
          api: _rideApi,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          title: const Text('라이딩 분석'),
          actions: [
            if (_store != null)
              _syncing
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      tooltip: '전체 다시 받기',
                      onPressed: () => _refresh(full: true),
                      icon: const Icon(Icons.sync),
                    ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            indicatorColor: _color,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white.withValues(alpha: 0.55),
            tabs: const [
              Tab(text: '파워 프로필'),
              Tab(text: '존 · 지구력'),
              Tab(text: '훈련 부하'),
              Tab(text: '랜도너 목표'),
              Tab(text: '동계 추이'),
            ],
          ),
        ),
        body: FutureBuilder<PowerProfile>(
          future: _profile,
          builder: (context, snap) {
            if (snap.hasError) {
              final e = snap.error;
              return StatusMessage(
                icon: Icons.cloud_off,
                title: e is ApiException ? e.message : '파워 기록을 불러오지 못했어요',
                color: _color,
                action: '다시 시도',
                onAction: _retry,
              );
            }
            final p = snap.data;
            if (p == null) {
              return const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text(
                      '파워 기록 계산 중 (처음엔 몇 초 걸려요)',
                      style: TextStyle(color: Color(0x99FFFFFF), fontSize: 12),
                    ),
                  ],
                ),
              );
            }
            if (p.rideCount == 0 || p.curve.isEmpty) {
              return StatusMessage(
                icon: Icons.bolt,
                title: '파워미터 기록이 없어요',
                detail: '파워미터로 기록한 가민 라이딩을 올리면 분석이 만들어져요',
                color: _color,
              );
            }
            return TabBarView(
              children: [
                _ProfileTab(profile: p, color: _color, onOpenRide: _openRide),
                _ZonesTab(profile: p, color: _color, onOpenRide: _openRide),
                _LoadTab(
                  ftp: p.ftpSetting,
                  rides: _loadRides,
                  today: _today,
                  color: _color,
                  onOpenRide: _openRide,
                ),
                _GoalTab(
                  profile: p,
                  load: _loadGoalData,
                  today: _today,
                  color: _color,
                ),
                RideTrendTab(
                  load: _powerApi.fetchTrend,
                  loadBikeNames: () async => {
                    for (final b in await (widget.bikeApi ?? BikeApi()).fetchBikes()) b.id: b.name,
                  },
                  today: _today,
                  color: _color,
                  onOpenRide: _openRide,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

typedef _OpenRide = void Function(int id, DateTime? date, String? name);

// ── 파워 프로필 ─────────────────────────────────────

class _ProfileTab extends StatefulWidget {
  const _ProfileTab({
    required this.profile,
    required this.color,
    required this.onOpenRide,
  });

  final PowerProfile profile;
  final Color color;
  final _OpenRide onOpenRide;

  @override
  State<_ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<_ProfileTab> {
  bool _perKg = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final color = widget.color;
    final muted = Colors.white.withValues(alpha: 0.55);
    final hasWeight = p.weightKg > 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          '파워미터 기록 ${p.rideCount}회 · ${formatNum(p.totalHours)}시간 · '
          '${formatThousands(p.totalKm)}km (${p.meterSince}부터)'
          '${hasWeight ? ' · 현재 체중 ${formatNum(p.weightKg)}kg' : ''}',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        _RiderTypeCard(type: p.riderType, color: color),
        const SizedBox(height: 12),
        _StatGrid(
          items: [
            (
              '추정 FTP',
              '${p.estimatedFtp}',
              'W',
              hasWeight
                  ? '${p.estimatedFtpWkg.toStringAsFixed(2)} W/kg · 20분×0.95'
                  : '20분×0.95',
            ),
            (
              '최근 90일 추정 FTP',
              p.recentEstimatedFtp > 0 ? '${p.recentEstimatedFtp}' : '-',
              'W',
              _ftpTrend(p),
            ),
            (
              p.ftpSettingEstimated ? '설정 FTP (추정값)' : '설정 FTP',
              '${p.ftpSetting}',
              'W',
              _ftpDiff(p.estimatedFtp, p.ftpSetting),
            ),
            (
              '후반 5분 파워 유지',
              p.durability.retention5mPct == null
                  ? '-'
                  : '${p.durability.retention5mPct}',
              '%',
              '2000kJ 이후 최고 / 전체 최고',
            ),
          ],
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            const Expanded(child: _SectionTitle('파워 커브')),
            if (hasWeight)
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  selectedBackgroundColor: color.withValues(alpha: 0.3),
                  selectedForegroundColor: Colors.white,
                  foregroundColor: muted,
                ),
                segments: const [
                  ButtonSegment(value: false, label: Text('W')),
                  ButtonSegment(value: true, label: Text('W/kg')),
                ],
                selected: {_perKg},
                onSelectionChanged: (s) => setState(() => _perKg = s.first),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text('시간별 최고 평균 파워', style: TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 12),
        SizedBox(
          height: 220,
          child: PowerCurveChart(
            curve: p.curve,
            color: color,
            perKg: _perKg,
            weightKg: p.weightKg,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _Legend(color: color, label: '전체'),
            const SizedBox(width: 16),
            const _Legend(color: recentColor, label: '최근 90일', dashed: true),
          ],
        ),
        const SizedBox(height: 16),
        for (final c in p.curve)
          _CurveRow(
            point: c,
            perKg: _perKg,
            onTap: c.activityId == null
                ? null
                : () => widget.onOpenRide(c.activityId!, c.date, c.name),
          ),
        const SizedBox(height: 20),
        _Notes(
          lines: [
            '파워 커브는 실제로 낸 최고값이라, 전력 테스트(스프린트 · 5분 · 20분 올아웃)를 한 적이 없으면 짧은 구간이 낮게 나오고 성향이 지구력 쪽으로 치우쳐요.',
            '성향 점수는 Coggan 파워 프로필 표(남성)의 최하단~최상단을 0~100 으로 근사한 상대값이에요.',
            'W/kg 는 그 기록을 낸 날의 인바디 체중으로 나눴어요(최근 90일 선은 현재 체중). 감량 중에도 예전 기록이 부풀려지지 않아요.',
            '${p.meterSince} 이전 라이딩의 파워는 파워미터 없이 앱이 추정한 값이라 뺐어요.',
          ],
        ),
      ],
    );
  }

  static String? _ftpTrend(PowerProfile p) {
    if (p.recentEstimatedFtp <= 0 || p.estimatedFtp <= 0) return null;
    final diff = p.recentEstimatedFtp - p.estimatedFtp;
    return diff == 0 ? '최고 기록과 같아요' : '최고 대비 ${_signed(diff)}W';
  }

  static String? _ftpDiff(int est, int setting) {
    if (est <= 0 || setting <= 0) return null;
    final diff = est - setting;
    if (diff.abs() < 5) return '추정값과 비슷해요';
    return diff > 0 ? '추정 FTP 가 ${diff}W 높아요' : '추정 FTP 가 ${-diff}W 낮아요';
  }
}

class _RiderTypeCard extends StatelessWidget {
  const _RiderTypeCard({required this.type, required this.color});

  final RiderType type;
  final Color color;

  static const _icons = {
    'sprinter': Icons.flash_on,
    'puncheur': Icons.sports_mma,
    'pursuiter': Icons.terrain,
    'tt': Icons.add_road,
    'allrounder': Icons.autorenew,
  };

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(_icons[type.type] ?? Icons.help_outline, color: color),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('라이더 성향', style: TextStyle(color: muted, fontSize: 12)),
                    const SizedBox(height: 2),
                    Text(
                      type.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (type.description.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(type.description, style: TextStyle(color: muted, fontSize: 13)),
          ],
          for (final s in type.scores) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: Text(s.label, style: const TextStyle(fontSize: 13))),
                Text(
                  '${s.wkg.toStringAsFixed(2)} W/kg · ',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                Text(
                  '${s.score}점',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: s.score / 100,
                minHeight: 6,
                color: color,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CurveRow extends StatelessWidget {
  const _CurveRow({required this.point, required this.perKg, this.onTap});

  final CurvePoint point;
  final bool perKg;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final c = point;
    final ride = [
      if (c.date case final d?) formatShortDate(d),
      if (c.name?.trim() case final n? when n.isNotEmpty) n,
    ].join(' ');

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(
          children: [
            SizedBox(
              width: 48,
              child: Text(c.label, style: TextStyle(color: muted, fontSize: 13)),
            ),
            SizedBox(
              width: 92,
              child: Text(
                perKg ? '${c.wkg.toStringAsFixed(2)} W/kg' : '${c.watts}W',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
            SizedBox(
              width: 58,
              child: Text(
                c.recentWatts > 0 ? '${c.recentWatts}W' : '-',
                style: const TextStyle(color: recentColor, fontSize: 12),
              ),
            ),
            Expanded(
              child: Text(
                ride,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right, size: 18, color: muted),
          ],
        ),
      ),
    );
  }
}

// ── 존 · 지구력 ─────────────────────────────────────

const _zoneColors = [
  Color(0xFFCBD5E1),
  Color(0xFF60A5FA),
  Color(0xFF34D399),
  Color(0xFFFACC15),
  Color(0xFFFB923C),
  Color(0xFFF87171),
  Color(0xFFA855F7),
];

class _ZonesTab extends StatefulWidget {
  const _ZonesTab({
    required this.profile,
    required this.color,
    required this.onOpenRide,
  });

  final PowerProfile profile;
  final Color color;
  final _OpenRide onOpenRide;

  @override
  State<_ZonesTab> createState() => _ZonesTabState();
}

class _ZonesTabState extends State<_ZonesTab> {
  late int? _rideId = widget.profile.durability.longRides.firstOrNull?.activityId;

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final d = p.durability;
    final color = widget.color;
    final muted = Colors.white.withValues(alpha: 0.55);
    final ride = d.longRides.where((r) => r.activityId == _rideId).firstOrNull;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        const _SectionTitle('파워 존 시간 분포'),
        const SizedBox(height: 4),
        Text(
          '설정 FTP ${p.ftpSetting}W 기준 · 코스팅 포함',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 18,
            child: Row(
              children: [
                for (final (i, z) in p.zones.indexed)
                  if (z.pct > 0)
                    Expanded(
                      flex: (z.pct * 10).round().clamp(1, 1000),
                      child: ColoredBox(color: _zoneColors[i % _zoneColors.length]),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final (i, z) in p.zones.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: _zoneColors[i % _zoneColors.length],
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 28,
                  child: Text(
                    z.zone,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
                SizedBox(width: 56, child: Text(z.label, style: const TextStyle(fontSize: 13))),
                Expanded(
                  child: Text(z.range, style: TextStyle(color: muted, fontSize: 12)),
                ),
                Text(
                  '${formatNum(z.pct)}%',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                SizedBox(
                  width: 64,
                  child: Text(
                    _hours(z.seconds),
                    textAlign: TextAlign.right,
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 28),
        const _SectionTitle('피로 저항'),
        const SizedBox(height: 4),
        Text(
          '이미 한 일(kJ)이 쌓인 뒤에도 낼 수 있는 최고 파워',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        _Card(
          child: Column(
            children: [
              _BandRow(
                cells: const ['누적 일', '최고 5분', '최고 20분'],
                style: TextStyle(color: muted, fontSize: 12),
              ),
              for (final b in d.bands)
                _BandRow(
                  cells: [
                    b.label,
                    b.best5m > 0 ? '${b.best5m}W' : '-',
                    b.best20m > 0 ? '${b.best20m}W' : '-',
                  ],
                  style: const TextStyle(fontSize: 13),
                ),
            ],
          ),
        ),
        if (d.retention5mPct != null || d.retention20mPct != null) ...[
          const SizedBox(height: 8),
          Text(
            '2000kJ 이후 유지율: 5분 ${d.retention5mPct ?? '-'}% · 20분 ${d.retention20mPct ?? '-'}%',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        ],
        if (d.longRides.isNotEmpty) ...[
          const SizedBox(height: 28),
          const _SectionTitle('장거리 시간별 파워 · 심박'),
          const SizedBox(height: 4),
          Text(
            '4시간 이상 ${d.longRides.length}회'
            '${d.avgFadePct != null ? ' · 후반 파워 평균 ${_signedNum(d.avgFadePct!)}%' : ''}',
            style: TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _rideId,
            isExpanded: true,
            dropdownColor: const Color(0xFF2A2645),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.05),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            items: [
              for (final r in d.longRides)
                DropdownMenuItem(
                  value: r.activityId,
                  child: Text(
                    '${r.date == null ? '' : formatDate(r.date!)} ${r.name ?? ''} (${formatNum(r.km)}km)',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (id) => setState(() => _rideId = id),
          ),
          if (ride != null && ride.hourly.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              '이동 ${formatNum(ride.hours)}시간 · NP ${ride.np}W · ${formatThousands(ride.kj)}kJ'
              ' · 후반 파워 ${ride.fadePct == null ? '-' : '${_signedNum(ride.fadePct!)}%'}'
              '${ride.hrDriftPct != null ? ' · 심박 드리프트 ${_signed(ride.hrDriftPct!)}%' : ''}',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 200,
              child: HourlyPowerChart(ride: ride, color: color),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _Legend(color: color, label: '평균 파워(W)'),
                const SizedBox(width: 16),
                const _Legend(color: hrColor, label: '평균 심박(bpm)'),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => widget.onOpenRide(ride.activityId, ride.date, ride.name),
                child: Text('라이딩 보기', style: TextStyle(color: color)),
              ),
            ),
          ],
        ],
        const SizedBox(height: 12),
        const _Notes(
          lines: [
            '존은 Coggan 7존(FTP 대비 55 · 75 · 90 · 105 · 120 · 150%)이고, 멈춰서 페달을 안 돌린 시간도 Z1 에 들어가요.',
            '심박 드리프트: 처음 대비 마지막 1/4 구간에서 같은 파워에 심박이 얼마나 더 올랐는지예요(+ 면 피로 · 탈수 신호).',
          ],
        ),
      ],
    );
  }
}

class _BandRow extends StatelessWidget {
  const _BandRow({required this.cells, required this.style});

  final List<String> cells;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Expanded(flex: 4, child: Text(cells[0], style: style)),
        Expanded(flex: 3, child: Text(cells[1], style: style, textAlign: TextAlign.right)),
        Expanded(flex: 3, child: Text(cells[2], style: style, textAlign: TextAlign.right)),
      ],
    ),
  );
}

// ── 훈련 부하 ───────────────────────────────────────

class _LoadTab extends StatelessWidget {
  const _LoadTab({
    required this.ftp,
    required this.rides,
    required this.today,
    required this.color,
    required this.onOpenRide,
  });

  final int ftp;
  final Future<List<Ride>> Function() rides;
  final DateTime today;
  final Color color;
  final _OpenRide onOpenRide;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Ride>>(
      future: rides(),
      builder: (context, snap) {
        if (snap.hasError) {
          final e = snap.error;
          return StatusMessage(
            icon: Icons.cloud_off,
            title: e is ApiException ? e.message : '라이딩 목록을 불러오지 못했어요',
            color: color,
          );
        }
        final list = snap.data;
        if (list == null) return const Center(child: CircularProgressIndicator());
        if (ftp <= 0) {
          return StatusMessage(
            icon: Icons.tune,
            title: 'FTP 가 없어 훈련 부하를 계산할 수 없어요',
            color: color,
          );
        }
        return _LoadView(
          rides: list,
          ftp: ftp,
          today: today,
          color: color,
          onOpenRide: onOpenRide,
        );
      },
    );
  }
}

class _LoadView extends StatelessWidget {
  const _LoadView({
    required this.rides,
    required this.ftp,
    required this.today,
    required this.color,
    required this.onOpenRide,
  });

  final List<Ride> rides; // 최신순
  final int ftp;
  final DateTime today;
  final Color color;
  final _OpenRide onOpenRide;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final all = trainingLoad(
      rides,
      ftp,
      from: DateTime(today.year, today.month, today.day - _loadShownDays - _loadWarmupDays),
      to: today,
    );
    final shown = all.sublist(all.length - _loadShownDays - 1);
    final now = shown.last;
    final weekAgo = shown[shown.length - 8];
    final condition = LoadCondition.of(now.tsb);
    final recent = [
      for (final r in rides)
        if (estimateTss(r, ftp) case final tss?) (r, tss),
    ].take(10).toList();
    final week = shown.skip(shown.length - 7).fold(0.0, (s, d) => s + d.tss);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('오늘 컨디션', style: TextStyle(color: muted, fontSize: 12)),
              const SizedBox(height: 4),
              Text(
                condition.label,
                style: const TextStyle(
                  color: tsbColor,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(condition.advice, style: TextStyle(color: muted, fontSize: 13)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _StatGrid(
          items: [
            ('체력 (CTL)', '${now.ctl.round()}', '', '1주 전 대비 ${_signed(now.ctl.round() - weekAgo.ctl.round())}'),
            ('피로 (ATL)', '${now.atl.round()}', '', '1주 전 대비 ${_signed(now.atl.round() - weekAgo.atl.round())}'),
            ('컨디션 (TSB)', _signed(now.tsb.round()), '', '체력 - 피로'),
            ('최근 7일 TSS', '${week.round()}', '', 'FTP ${ftp}W 기준'),
          ],
        ),
        const SizedBox(height: 24),
        const _SectionTitle('최근 90일 추이'),
        const SizedBox(height: 12),
        SizedBox(height: 220, child: TrainingLoadChart(days: shown)),
        const SizedBox(height: 8),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _Legend(color: ctlColor, label: '체력'),
            SizedBox(width: 16),
            _Legend(color: atlColor, label: '피로'),
            SizedBox(width: 16),
            _Legend(color: tsbColor, label: '컨디션'),
          ],
        ),
        if (recent.isNotEmpty) ...[
          const SizedBox(height: 24),
          const _SectionTitle('최근 라이딩 부하'),
          const SizedBox(height: 8),
          for (final (r, tss) in recent)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => onOpenRide(r.id, r.startTime, r.name),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Text(
                        formatShortDate(r.startTime),
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        r.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    Text(
                      'IF ${(loadPower(r)! / ftp).toStringAsFixed(2)} · ',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    SizedBox(
                      width: 56,
                      child: Text(
                        'TSS ${tss.round()}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
        const SizedBox(height: 20),
        const _Notes(
          lines: [
            '체력은 42일, 피로는 7일 동안의 훈련 부하(TSS) 지수 평균이고, 컨디션은 전날 체력 - 전날 피로예요.',
            'TSS 는 시간 × IF² × 100 이고 IF 는 NP / FTP 예요. NP 가 없는 라이딩만 평균 파워로 추정해서 조금 낮게 나와요. 파워 없는 라이딩은 빠져요.',
          ],
        ),
      ],
    );
  }
}

// ── 랜도너 목표 ─────────────────────────────────────

class _GoalTab extends StatelessWidget {
  const _GoalTab({
    required this.profile,
    required this.load,
    required this.today,
    required this.color,
  });

  final PowerProfile profile;
  final Future<_GoalData> Function() load;
  final DateTime today;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_GoalData>(
      future: load(),
      builder: (context, snap) {
        if (snap.hasError) {
          final e = snap.error;
          return StatusMessage(
            icon: Icons.cloud_off,
            title: e is ApiException ? e.message : '라이딩 목록을 불러오지 못했어요',
            color: color,
          );
        }
        final data = snap.data;
        if (data == null) return const Center(child: CircularProgressIndicator());
        final rideList = data.rides;
        final ftp = profile.ftpSetting;
        final ctl = ftp <= 0
            ? null
            : trainingLoad(
                rideList,
                ftp,
                from: DateTime(today.year, today.month, today.day - _loadShownDays - _loadWarmupDays),
                to: today,
              ).last.ctl;
        return _GoalView(
          profile: profile,
          ctl: ctl,
          results: data.results,
          prefs: data.prefs,
          training: data.training,
          today: today,
          color: color,
        );
      },
    );
  }
}

class _GoalData {
  const _GoalData({
    required this.rides,
    required this.results,
    this.prefs,
    this.training,
  });

  final List<Ride> rides;
  final List<RandoResult> results;
  final RandoGoalPrefs? prefs; // 폰에 저장한 랜도너 목표
  final TrainingGoal? training; // 웹의 FTP 훈련 목표
}

class _GoalView extends StatefulWidget {
  const _GoalView({
    required this.profile,
    required this.ctl,
    required this.results,
    required this.today,
    required this.color,
    this.prefs,
    this.training,
  });

  final PowerProfile profile;
  final double? ctl;
  final List<RandoResult> results;
  final RandoGoalPrefs? prefs;
  final TrainingGoal? training;
  final DateTime today;
  final Color color;

  @override
  State<_GoalView> createState() => _GoalViewState();
}

class _GoalViewState extends State<_GoalView> {
  // 저장해 둔 목표가 있으면 그걸로 시작
  late RandoGoal _goal = widget.prefs?.goal ?? RandoGoal.b1200;
  late double _rest = widget.prefs?.restHours ?? _goal.defaultRestHours;
  late DateTime? _event = widget.prefs?.event;

  // 바꿀 때마다 폰에 저장 (다음에 열면 그대로)
  void _save() =>
      RandoGoalPrefs(goal: _goal, restHours: _rest, event: _event).save();

  static const _statusStyle = {
    CheckStatus.met: ('달성', Color(0xFF34D399)),
    CheckStatus.close: ('근접', Color(0xFFFACC15)),
    CheckStatus.short: ('부족', Color(0xFFF87171)),
    CheckStatus.noData: ('기록 없음', Color(0x80FFFFFF)),
  };

  @override
  Widget build(BuildContext context) {
    final goal = _goal;
    final color = widget.color;
    final muted = Colors.white.withValues(alpha: 0.55);
    final ftp = widget.profile.ftpSetting;
    final checks = randoChecks(
      goal: goal,
      restHours: _rest,
      profile: widget.profile,
      ctl: widget.ctl,
      results: widget.results,
      now: widget.today,
    );
    final met = checks.where((c) => c.status == CheckStatus.met).length;
    final maxRest = (goal.limitHours * 0.4 * 2).roundToDouble() / 2; // 30분 단위

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final g in RandoGoal.values)
              ChoiceChip(
                label: Text(g.label),
                selected: g == goal,
                showCheckmark: false,
                selectedColor: color.withValues(alpha: 0.3),
                onSelected: (_) {
                  setState(() {
                    _goal = g;
                    _rest = g.defaultRestHours;
                  });
                  _save();
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${formatThousands(goal.distanceKm)}km · 제한 ${goal.limitLabel}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(goal.detail, style: TextStyle(color: muted, fontSize: 12)),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text('쉬는 시간 (수면 · 보급)', style: TextStyle(color: muted, fontSize: 13)),
                  const Spacer(),
                  Text(
                    '${formatNum(_rest)}시간',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              Slider(
                value: _rest.clamp(0.0, maxRest),
                min: 0,
                max: maxRest,
                divisions: (maxRest * 2).round(),
                activeColor: color,
                onChanged: (v) => setState(() => _rest = v),
                onChangeEnd: (_) => _save(),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: _GoalNumber(
                      title: '필요한 주행 속도',
                      value: goal.requiredMovingSpeed(_rest).toStringAsFixed(1),
                      unit: 'km/h',
                    ),
                  ),
                  Expanded(
                    child: _GoalNumber(
                      title: '장거리 목표 파워 (NP)',
                      value: ftp <= 0
                          ? '-'
                          : '${(ftp * (goal.maxIf - 0.1)).round()}~${(ftp * goal.maxIf).round()}',
                      unit: 'W',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '달리는 시간 ${formatNum(goal.limitHours - _rest)}시간 · FTP ${ftp}W × IF ${(goal.maxIf - 0.1).toStringAsFixed(2)}~${goal.maxIf.toStringAsFixed(2)}',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
        if (widget.training case final t?) ...[
          const SizedBox(height: 12),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('웹에 잡아 둔 훈련 목표 (${t.focus})', style: TextStyle(color: muted, fontSize: 12)),
                const SizedBox(height: 4),
                Text(t.summary, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                if (t.notes?.isNotEmpty == true) ...[
                  const SizedBox(height: 4),
                  Text(t.notes!, style: TextStyle(color: muted, fontSize: 12)),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            const Expanded(child: _SectionTitle('내 기록과 비교')),
            Text(
              '$met / ${checks.length} 달성',
              style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final c in checks) ...[
          _CheckCard(check: c, style: _statusStyle[c.status]!),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 4),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => WinterCoachScreen(
                goal: goal,
                restHours: _rest,
                checks: checks,
                today: widget.today,
                initialEvent: _event,
                trainingGoal: widget.training,
                // 코칭 화면에서 고른 대회 시기도 저장
                onEventChanged: (e) {
                  _event = e;
                  _save();
                },
              ),
            ),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: color,
            minimumSize: const Size.fromHeight(48),
          ),
          icon: const Icon(Icons.auto_awesome),
          label: const Text('이 목표로 동계 코칭 받기'),
        ),
        const SizedBox(height: 4),
        Text(
          '코치가 라이딩 · 체성분 · 식단 · 웨이트 기록을 같이 보고 페이싱 · 체형 · 동계 계획을 알려 줘요',
          textAlign: TextAlign.center,
          style: TextStyle(color: muted, fontSize: 11),
        ),
        const SizedBox(height: 16),
        const SizedBox(height: 8),
        const _Notes(
          lines: [
            '제한 시간은 ACP 규정(200km 13시간 30분 · 300km 20시간 · 400km 27시간 · 600km 40시간 · 1000km 75시간 · 1200km 90시간)이고, 1200km 자격 시리즈는 PBP 규정이에요.',
            'IF · 후반 유지 · 심박 드리프트 · 체력 목표는 장거리 페이싱에서 흔히 쓰는 범위를 앱이 단계별로 정한 참고값이에요. 합격선이 아니라 어느 쪽을 보강할지 보는 용도예요.',
            '장거리 값은 최근 4시간 이상 라이딩(최대 5회) 평균이고, 체력은 평균 파워로 추정한 TSS 기준이에요.',
          ],
        ),
      ],
    );
  }
}

class _GoalNumber extends StatelessWidget {
  const _GoalNumber({required this.title, required this.value, required this.unit});

  final String title;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            text: value,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            children: [
              TextSpan(
                text: ' $unit',
                style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w400),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CheckCard extends StatelessWidget {
  const _CheckCard({required this.check, required this.style});

  final TargetCheck check;
  final (String, Color) style;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final (label, statusColor) = style;
    final c = check;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  c.title,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  label,
                  style: TextStyle(color: statusColor, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('내 기록', style: TextStyle(color: muted, fontSize: 11)),
                    const SizedBox(height: 2),
                    Text(c.mine, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('목표', style: TextStyle(color: muted, fontSize: 11)),
                    const SizedBox(height: 2),
                    Text(c.target, style: const TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            ],
          ),
          if (c.hint != null && (c.status == CheckStatus.short || c.status == CheckStatus.close)) ...[
            const SizedBox(height: 10),
            Text('→ ${c.hint}', style: TextStyle(color: muted, fontSize: 12, height: 1.4)),
          ],
        ],
      ),
    );
  }
}

// ── 공통 ───────────────────────────────────────────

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

// 2열 수치 카드: (제목, 값, 단위, 설명)
class _StatGrid extends StatelessWidget {
  const _StatGrid({required this.items});

  final List<(String, String, String, String?)> items;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    Widget cell((String, String, String, String?) item) {
      final (title, value, unit, sub) = item;
      return Expanded(
        child: _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(color: muted, fontSize: 12)),
              const SizedBox(height: 6),
              Text.rich(
                TextSpan(
                  text: value,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  children: [
                    if (unit.isNotEmpty)
                      TextSpan(
                        text: ' $unit',
                        style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w400),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                sub ?? '',
                maxLines: 2,
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < items.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                cell(items[i]),
                const SizedBox(width: 10),
                if (i + 1 < items.length) cell(items[i + 1]) else const Spacer(),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
  );
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label, this.dashed = false});

  final Color color;
  final String label;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (dashed)
        Row(
          children: [
            for (var i = 0; i < 3; i++)
              Container(
                width: 4,
                height: 3,
                margin: const EdgeInsets.only(right: 2),
                color: color,
              ),
          ],
        )
      else
        Container(width: 16, height: 3, color: color),
      const SizedBox(width: 6),
      Text(
        label,
        style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12),
      ),
    ],
  );
}

class _Notes extends StatelessWidget {
  const _Notes({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.45);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('· $l', style: TextStyle(color: muted, fontSize: 11, height: 1.4)),
          ),
      ],
    );
  }
}

String _signed(int v) => v > 0 ? '+$v' : '$v';

String _signedNum(double v) => v > 0 ? '+${formatNum(v)}' : formatNum(v);

String _hours(int sec) =>
    sec >= 3600 ? '${(sec / 3600).toStringAsFixed(1)}시간' : '${(sec / 60).round()}분';

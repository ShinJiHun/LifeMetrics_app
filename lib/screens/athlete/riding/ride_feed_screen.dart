import 'package:flutter/material.dart';

import '../../../models/athlete_section.dart';
import '../../../models/ride.dart';
import '../../../services/api_client.dart';
import '../../../services/ride_api.dart';
import '../../../services/ride_store.dart';
import '../../../utils/format.dart';
import 'ddareungi_strava_screen.dart';
import 'ride_detail_screen.dart';
import 'ride_route_map.dart';

// 라이딩 기록: 스트라바 피드처럼 최신 라이딩부터 카드로.
// 폰 캐시(RideStore)가 있으면 저장된 기록을 바로 보여 주고 뒤에서 새 기록만 받아 갱신.
// api 만 주면(테스트) 예전처럼 서버에서 페이지씩 받음
class RideFeedScreen extends StatefulWidget {
  const RideFeedScreen({super.key, this.api, this.store});

  final RideApi? api;
  final RideStore? store;

  @override
  State<RideFeedScreen> createState() => _RideFeedScreenState();
}

class _RideFeedScreenState extends State<RideFeedScreen> {
  static final _color = AthleteSection.riding.color;

  late final RideApi _api = widget.api ?? RideApi();
  late final RideStore? _store =
      widget.store ?? (widget.api == null ? RideStore.shared : null);
  bool _syncing = false; // 캐시를 서버와 맞추는 중 (처음 전체 받기 포함)

  // 한 번에 받는 개수. 스크롤이 끝에 닿으면 다음 페이지
  static const _pageSize = 10;

  List<Ride>? _rides; // 최신순, 로딩 중엔 null
  String? _error;
  int _page = 0; // 마지막으로 받은 페이지
  bool _hasMore = true;
  bool _loadingMore = false;
  String? _bike; // 고른 자전거 (라이딩의 bikeLabel). null 이면 전체, _noBike 면 자전거 없는 기록

  static const _noBike = '\u0000';

  // 자전거별 라이딩 수 (많은 순). 기록에 자전거가 없으면 _noBike
  static List<(String, int)> _bikeCounts(List<Ride> rides) {
    final counts = <String, int>{};
    for (final r in rides) {
      final k = r.bikeLabel ?? _noBike;
      counts[k] = (counts[k] ?? 0) + 1;
    }
    return counts.entries.map((e) => (e.key, e.value)).toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  // 처음부터 다시 (당겨서 새로고침 포함)
  Future<void> _load() async {
    if (_store != null) return _loadCached();
    try {
      final rides = await _api.fetchRides(page: 0, size: _pageSize);
      if (mounted) {
        setState(() {
          _rides = rides;
          _page = 0;
          _hasMore = rides.length >= _pageSize;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  // 캐시: 저장된 기록을 먼저 보여 주고, 서버와 맞춘 뒤 바뀐 게 있으면 다시 그림.
  // 서버에 못 붙어도 저장된 기록이 있으면 그대로 두고 알림만
  Future<void> _loadCached({bool full = false}) async {
    final store = _store!;
    try {
      final cached = await store.rides();
      if (mounted && cached.isNotEmpty) {
        setState(() {
          _rides = cached;
          _hasMore = false;
          _error = null;
        });
      }
      if (mounted) setState(() => _syncing = true);
      final r = await store.sync(full: full);
      if (!mounted) return;
      if (r.changed || cached.isEmpty) {
        final fresh = await store.rides();
        if (!mounted) return;
        setState(() {
          _rides = fresh;
          _hasMore = false;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (_rides == null) {
        setState(() => _error = e.message);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('저장된 기록을 보여 줘요 (${e.message})')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  // Strava 따릉이 가져오기. 저장한 게 있으면 피드를 서버와 다시 맞춤
  Future<void> _openStravaImport() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const DdareungiStravaScreen()),
    );
    if (saved != true || !mounted) return;
    // 가져온 기록이 최근 라이딩보다 예전 날짜일 수 있어(증분 범위 밖) 캐시는 전체로 다시 맞춤
    await (_store != null ? _loadCached(full: true) : _load());
  }

  // 다음 페이지를 이어 붙임. 실패하면 더 받지 않고 끝에 안내만
  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _rides == null) return;
    _loadingMore = true;
    try {
      final next = await _api.fetchRides(page: _page + 1, size: _pageSize);
      if (!mounted) return;
      setState(() {
        final seen = {for (final r in _rides!) r.id};
        _rides = [..._rides!, ...next.where((r) => seen.add(r.id))];
        _page++;
        _hasMore = next.length >= _pageSize;
      });
    } on ApiException {
      if (mounted) setState(() => _hasMore = false);
    } finally {
      _loadingMore = false;
    }
  }

  Future<void> _retry() async {
    setState(() {
      _error = null;
      _rides = null;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('라이딩 기록'),
        actions: [
          IconButton(
            tooltip: 'Strava 따릉이 가져오기',
            onPressed: _openStravaImport,
            icon: const Icon(Icons.pedal_bike),
          ),
          if (_store != null)
            IconButton(
              tooltip: '전체 다시 받기',
              onPressed: _syncing ? null : () => _loadCached(full: true),
              icon: const Icon(Icons.sync),
            ),
        ],
        bottom: _syncing && _rides != null
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: switch ((_rides, _error)) {
        (null, final String error) => _Message(
          icon: Icons.cloud_off,
          text: error,
          color: _color,
          onRetry: _retry,
        ),
        (null, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              if (_store != null) ...[
                const SizedBox(height: 12),
                Text(
                  '처음이라 전체 라이딩 기록을 받는 중이에요',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
        (final List<Ride> rides, _) => RefreshIndicator(
          onRefresh: _load,
          child: rides.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    const SizedBox(height: 120),
                    _Message(
                      icon: Icons.directions_bike,
                      text: '아직 라이딩 기록이 없어요',
                      color: _color,
                    ),
                  ],
                )
              : _list(rides),
        ),
      },
    );
  }

  // 자전거가 둘 이상이면 맨 위에 자전거 칩, 고른 자전거 기록만
  Widget _list(List<Ride> all) {
    final bikes = _bikeCounts(all);
    final chips = bikes.length > 1;
    final bike = chips && bikes.any((b) => b.$1 == _bike) ? _bike : null;
    final rides = bike == null
        ? all
        : all.where((r) => (r.bikeLabel ?? _noBike) == bike).toList();
    final head = chips ? 1 : 0;
    return ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  itemCount: head + rides.length + (_hasMore ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (_, index) {
                    if (chips && index == 0) {
                      // 칩이 화면 밖으로 숨지 않게 줄바꿈
                      return Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final (label, count) in [(null, all.length), ...bikes])
                              ChoiceChip(
                                  label: Text(
                                    '${switch (label) {
                                      null => '전체',
                                      _noBike => '자전거 없음',
                                      final String l => l,
                                    }} $count',
                                  ),
                                  selected: bike == label,
                                  onSelected: (_) => setState(() => _bike = label),
                                ),
                          ],
                      );
                    }
                    final i = index - head;
                    // 끝에 닿으면 다음 페이지
                    if (i == rides.length) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _loadMore(),
                      );
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    return RideCard(
                      key: ValueKey(rides[i].id),
                      ride: rides[i],
                      api: _api,
                    );
                  },
                );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    required this.color,
    this.onRetry,
  });

  final IconData icon;
  final String text;
  final Color color;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: color),
            const SizedBox(height: 16),
            Text(
              text,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onRetry,
                style: FilledButton.styleFrom(backgroundColor: color),
                icon: const Icon(Icons.refresh),
                label: const Text('다시 시도'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// 피드 카드: 머리글 → 제목 → 핵심 기록 3개 → 경로 지도 → 보조 기록
class RideCard extends StatelessWidget {
  const RideCard({super.key, required this.ride, this.api});

  static const routeColor = Color(0xFFFC4C02); // 스트라바 오렌지

  final Ride ride;
  final RideApi? api; // 상세 화면에 넘김

  @override
  Widget build(BuildContext context) {
    final r = ride;
    final color = AthleteSection.riding.color;
    final muted = Colors.white.withValues(alpha: 0.55);
    final extras = [
      if (r.avgPower != null) ('평균 파워', '${r.avgPower!.round()} W'),
      if (r.avgHeartRate != null) ('평균 심박', '${r.avgHeartRate!.round()} bpm'),
      if (r.calories != null) ('칼로리', '${formatThousands(r.calories!)} kcal'),
      if (r.relativeEffort != null) ('상대적 노력', '${r.relativeEffort}'),
    ];

    // 카드 어디를 눌러도 상세로. 지도가 탭을 먹지 않게 InkWell 을 맨 위에 덮음
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Stack(
        children: [
          _content(r, color, muted, extras),
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => RideDetailScreen(ride: r, api: api),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(
    Ride r,
    Color color,
    Color muted,
    List<(String, String)> extras,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: color.withValues(alpha: 0.2),
                child: Icon(Icons.directions_bike, color: color, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatDateTime(r.startTime),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (r.bikeLabel != null)
                      Text(
                        r.bikeLabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                  ],
                ),
              ),
              if (r.rideType != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    r.rideType!.label,
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Text(
            r.title,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Row(
            children: [
              _Stat(
                label: '거리',
                value: r.distanceMeters == null
                    ? '-'
                    : '${(r.distanceMeters! / 1000).toStringAsFixed(2)} km',
              ),
              _Stat(
                label: '획득고도',
                value: r.elevationGain == null
                    ? '-'
                    : '${formatThousands(r.elevationGain!)} m',
              ),
              _Stat(
                label: '시간',
                value: r.movingSeconds == null
                    ? '-'
                    : formatDuration(r.movingSeconds!),
              ),
            ],
          ),
        ),
        // 피드에서는 스크롤을 막지 않도록 정지 지도
        AspectRatio(
          aspectRatio: 16 / 10,
          child: RideRouteMap(route: r.route, color: routeColor),
        ),
        if (extras.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                for (final (label, value) in extras)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$label ',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                        TextSpan(
                          text: value,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

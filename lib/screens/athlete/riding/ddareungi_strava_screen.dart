import 'package:flutter/material.dart';

import '../../../models/ddareungi_strava.dart';
import '../../../services/api_client.dart';
import '../../../services/ddareungi_api.dart';
import '../../../utils/format.dart';
import '../../../widgets/admin_login_dialog.dart';

// 라이딩 기록 > Strava 따릉이 가져오기.
// Strava 에 장비(Gear) 이름 "따릉이"로 기록한 활동을 서버가 받아 따릉이 기록으로 저장
// (실제 GPS 경로 · 심박 포함, 같은 시간대에 캡처로 올린 기록은 Strava 데이터로 교체).
// 찾기(미리보기) → 확인 → 가져오기. 저장한 게 있으면 true 를 돌려주며 닫힘
class DdareungiStravaScreen extends StatefulWidget {
  const DdareungiStravaScreen({super.key, this.api});

  final DdareungiApi? api;

  @override
  State<DdareungiStravaScreen> createState() => _DdareungiStravaScreenState();
}

const _strava = Color(0xFFFC4C02);
const _days = [7, 30, 90];

class _DdareungiStravaScreenState extends State<DdareungiStravaScreen> {
  late final DdareungiApi _api = widget.api ?? DdareungiApi();

  int _period = 30;
  String? _busy; // 'preview' | 'save'
  DdareungiStravaResult? _result;
  bool _saved = false; // 가져오기를 한 번 했음 (닫을 때 피드 새로고침)
  String? _error;

  Future<void> _run({required bool dryRun}) async {
    setState(() {
      _busy = dryRun ? 'preview' : 'save';
      _error = null;
    });
    try {
      DdareungiStravaResult r;
      try {
        r = await _api.importFromStrava(days: _period, dryRun: dryRun);
      } on AdminRequiredException {
        if (!mounted || !await loginAdminWithDialog(context, _api.loginAdmin)) {
          throw const ApiException('관리자 로그인이 필요해요');
        }
        r = await _api.importFromStrava(days: _period, dryRun: dryRun);
      }
      if (!mounted) return;
      setState(() {
        _result = r;
        if (!dryRun && r.savedCount > 0) _saved = true;
      });
      if (!dryRun && r.savedCount > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('따릉이 기록 ${r.savedCount}건을 가져왔어요')),
        );
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final r = _result;
    final savable = r != null && r.newCount + r.replaceCount > 0;

    // 뒤로가기도 가져온 게 있는지(_saved)를 돌려주도록 직접 닫음. 서버 작업 중엔 닫지 않음
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _busy == null) Navigator.of(context).pop(_saved);
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          title: const Text('Strava 따릉이 가져오기'),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text(
              'Strava 장비(Gear) 이름이 "따릉이"인 활동만 가져와요. 실제 GPS 경로 · 심박이 같이 들어오고, '
              '같은 시간대에 캡처로 올린 따릉이 기록이 있으면 그 기록을 Strava 데이터로 바꿔요.',
              style: TextStyle(color: muted, fontSize: 13, height: 1.45),
            ),
            const SizedBox(height: 16),
            // 좁은 폰에서도 넘치지 않게 줄바꿈
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final d in _days)
                  ChoiceChip(
                    label: Text('최근 $d일'),
                    selected: _period == d,
                    showCheckmark: false,
                    selectedColor: _strava.withValues(alpha: 0.3),
                    onSelected: _busy != null
                        ? null
                        : (_) => setState(() {
                            _period = d;
                            _result = null;
                          }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy != null ? null : () => _run(dryRun: true),
              style: FilledButton.styleFrom(
                backgroundColor: _strava,
                minimumSize: const Size.fromHeight(46),
              ),
              icon: _busy == 'preview'
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.search),
              label: Text(_busy == 'preview' ? 'Strava 에서 찾는 중…' : '찾기'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(color: Color(0xFFF87171), fontSize: 13),
              ),
            ],
            if (r != null) ...[
              const SizedBox(height: 16),
              Text(
                'Strava 활동 ${r.scanned}건 확인'
                '${r.gears.isNotEmpty ? ' · 장비: ${r.gears.join(', ')}' : ''}',
                style: TextStyle(color: muted, fontSize: 12),
              ),
              if (r.message != null) ...[
                const SizedBox(height: 6),
                Text(
                  r.message!,
                  style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 13),
                ),
              ],
              const SizedBox(height: 8),
              for (final ride in r.rides) _RideTile(ride: ride),
              if (savable) ...[
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy != null ? null : () => _run(dryRun: false),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF15803D),
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: Text(
                    _busy == 'save'
                        ? '가져오는 중…'
                        : [
                            if (r.newCount > 0) '${r.newCount}건 추가',
                            if (r.replaceCount > 0) '${r.replaceCount}건 교체',
                          ].join(' · '),
                  ),
                ),
              ],
              if (_saved) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  child: const Text('완료'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _RideTile extends StatelessWidget {
  const _RideTile({required this.ride});

  final DdareungiStravaRide ride;

  static const _statusColors = {
    'saved': Color(0xFF34D399),
    'replaced': Color(0xFF34D399),
    'preview': Color(0xFF60A5FA),
    'replace': Color(0xFFFACC15),
    'duplicate': Color(0x80FFFFFF),
    'fail': Color(0xFFF87171),
  };

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final r = ride;
    final color = _statusColors[r.status] ?? muted;
    final start = r.startTime;
    final detail = [
      if (start != null)
        '${formatShortDate(start)} ${start.hour}:${start.minute.toString().padLeft(2, '0')}',
      if (r.distanceKm != null) '${formatNum(r.distanceKm!)}km',
      if (r.durationMin != null) '${r.durationMin}분',
      if (r.avgHeartRate != null) '♥${r.avgHeartRate}',
      if (r.calories != null) '${r.calories}kcal${r.caloriesEstimated ? '(추정)' : ''}',
      r.hasRoute ? 'GPS 경로' : '경로 없음',
    ].join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  r.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  r.statusLabel,
                  style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(detail, style: TextStyle(color: muted, fontSize: 12)),
          if (r.message != null) ...[
            const SizedBox(height: 4),
            Text(
              r.message!,
              style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

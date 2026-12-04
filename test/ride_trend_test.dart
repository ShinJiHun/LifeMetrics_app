import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lifemetrics_app/models/ride_trend.dart';
import 'package:lifemetrics_app/screens/athlete/riding/ride_trend_tab.dart';

Map<String, dynamic> _ride(int id, String date, int sec, double ef, double? drift, int cad, double grind) => {
  'activityId': id,
  'date': date,
  'name': '라이딩 $id',
  'km': 30.0,
  'movingSec': sec,
  'np': 150,
  'avgHr': 125,
  'ef': ef,
  'driftPct': drift,
  'avgCadence': cad,
  'lowCadencePct': 40.0,
  'grindPct': grind,
};

final _json = {
  'ftp': 210,
  'rides': [
    _ride(4, '2026-12-01', 3600, 1.26, 6.0, 80, 6),
    _ride(1, '2026-10-20', 3600, 1.10, 8.0, 66, 25),
    _ride(2, '2026-10-27', 3600, 1.14, null, 68, 21),
    _ride(3, '2026-11-24', 7200, 1.20, 4.0, 74, 12),
  ],
};

void main() {
  final today = DateTime(2026, 12, 2);

  test('RideTrend: 주별 묶음 · 최근 4주 vs 그 전 4주 (이동 시간 가중)', () {
    final t = RideTrend.fromJson(_json);
    expect(t.rides.map((r) => r.id), [1, 2, 3, 4]); // 날짜순
    // 월요일 시작 주 (10/20 · 10/27 · 11/24 는 화요일)
    expect(t.weeks().map((w) => w.start), [
      DateTime(2026, 10, 19),
      DateTime(2026, 10, 26),
      DateTime(2026, 11, 23),
      DateTime(2026, 11, 30),
    ]);
    final (now, before) = t.recentVsBefore(today);
    expect(now.rides, 2);
    expect(now.ef, closeTo(1.22, 1e-9));
    expect(now.drift, closeTo(4.667, 1e-3));
    expect(now.cadence, closeTo(76, 1e-9));
    expect(now.grind, closeTo(10, 1e-9));
    expect(before.rides, 2);
    expect(before.ef, closeTo(1.12, 1e-9));
    expect(before.drift, 8.0); // 드리프트가 없는 라이딩은 뺌
    expect(t.driftRides.length, 3);
  });

  testWidgets('동계 추이 탭: 비교 · 그래프 · 드리프트 목록', (tester) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    int? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: RideTrendTab(
            load: () async => RideTrend.fromJson(_json),
            today: today,
            color: Colors.orange,
            onOpenRide: (id, _, _) => opened = id,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('라이딩 2회 vs 2회'), findsOneWidget);
    expect(find.text('1.22'), findsOneWidget);
    expect(find.text('▲0.10'), findsOneWidget);
    expect(find.text('4.7%'), findsOneWidget);
    expect(find.text('▼3.3'), findsOneWidget);
    expect(find.text('76rpm'), findsOneWidget);
    expect(find.text('▲9'), findsOneWidget);
    expect(find.text('10.0%'), findsOneWidget);
    expect(find.text('▼13.0'), findsOneWidget);
    expect(find.text('효율 지수 (주별)'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('6.0%'), 200);
    await tester.tap(find.text('6.0%'));
    expect(opened, 4);
  });
}

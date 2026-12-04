import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lifemetrics_app/models/ride_trend.dart';
import 'package:lifemetrics_app/screens/athlete/riding/ride_trend_tab.dart';
import 'package:lifemetrics_app/services/athlete_coach_api.dart';

Map<String, dynamic> _ride(int id, String date, int sec, double ef, double? drift, int cad, double grind, {int bike = 6}) => {
  'activityId': id,
  'bikeId': bike,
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
    _ride(1, '2026-10-20', 3600, 1.10, 8.0, 66, 25, bike: 2),
    _ride(2, '2026-10-27', 3600, 1.14, null, 68, 21, bike: 2),
    _ride(5, '2026-10-21', 3600, 1.12, -13.4, 67, 23, bike: 2), // 측정 문제로 보이는 드리프트
    _ride(3, '2026-11-24', 7200, 1.20, 4.0, 74, 12),
  ],
};

void main() {
  final today = DateTime(2026, 12, 2);

  test('RideTrend: 주별 묶음 · 최근 4주 vs 그 전 4주 (이동 시간 가중)', () {
    final t = RideTrend.fromJson(_json);
    expect(t.rides.map((r) => r.id), [1, 5, 2, 3, 4]); // 날짜순
    expect(t.bikeCounts, [(2, 3), (6, 2)]);
    expect(t.forBike(6).rides.map((r) => r.id), [3, 4]);
    expect(t.rides[1].driftSuspicious, isTrue);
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
    expect(before.rides, 3);
    expect(before.ef, closeTo(1.12, 1e-9));
    expect(before.drift, 8.0); // 드리프트가 없거나 -5% 아래(측정 문제)인 라이딩은 뺌
    expect(t.driftRides.length, 4);
  });

  test('RideTrend: 한눈에 보기 해석 · AI 코치 질문', () {
    final t = RideTrend.fromJson(_json);
    const names = {6: 'GTR PRO TE', 2: '마리온'};
    expect(t.insights(bikeNames: names), [
      '효율 지수는 최근(11/30 주 1.26)이 최고 수준이에요.',
      '최근 4주 평균 케이던스는 72rpm으로 목표 85rpm보다 13rpm 낮아요. 가장 높았던 건 11/30 주 80rpm이에요.',
      '누르기 비율은 4주 중 2주가 목표 15%를 넘었고, 최근 주는 6.0%예요.',
      '1시간 이상 라이딩 3회 중 1회가 드리프트 5% 미만이라 지구력은 잘 버티고 있어요.',
      '자전거별: 마리온 EF 1.12 · 67rpm · 누르기 23% / GTR PRO TE EF 1.22 · 76rpm · 누르기 10%',
    ]);
    final prompt = t.coachPrompt(bikeNames: names);
    expect(prompt, contains('FTP 210 W'));
    expect(prompt, contains('11/30 | 1 | 1.0h | 1.26 | 6.0 | 80 | 6.0'));
    expect(prompt, contains('마리온 | 3 | 1.12 | 8.0 | 67 | 23.0'));
    expect(prompt, contains('10/21 | 라이딩 5 | 30 | -13.4'));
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
            loadBikeNames: () async => {6: 'GTR PRO TE', 2: '마리온'},
            coachApi: AthleteCoachApi(
              client: MockClient((req) async {
                expect(req.url.path, '/api/athlete/chat');
                final sent = jsonDecode(req.body) as Map<String, dynamic>;
                expect((sent['messages'] as List).single['content'], contains('동계 추이'));
                return http.Response.bytes(utf8.encode(jsonEncode({'reply': '여름 더위 영향이 커요.'})), 200);
              }),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('한눈에 보기'), findsOneWidget);
    expect(find.text('· 효율 지수는 최근(11/30 주 1.26)이 최고 수준이에요.'), findsOneWidget);
    await tester.tap(find.text('AI 코치에게 해석 받기'));
    await tester.pumpAndSettle();
    expect(find.text('여름 더위 영향이 커요.'), findsOneWidget);
    expect(find.text('AI 코치에게 해석 받기'), findsNothing);

    expect(find.text('라이딩 2회 vs 3회'), findsOneWidget);
    expect(find.text('전체 5'), findsOneWidget);
    expect(find.text('마리온 3'), findsOneWidget);
    expect(find.text('측정 확인 -13.4%'), findsOneWidget);
    expect(find.text('1.22'), findsOneWidget);
    expect(find.text('▲0.10'), findsOneWidget);
    expect(find.text('4.7%'), findsOneWidget);
    expect(find.text('▼3.3'), findsOneWidget);
    expect(find.text('76rpm'), findsOneWidget);
    expect(find.text('▲9'), findsOneWidget);
    expect(find.text('10.0%'), findsOneWidget);
    expect(find.text('▼13.0'), findsOneWidget);
    expect(find.text('효율 지수 (주별)'), findsOneWidget);

    // AI 해석(SelectableText)도 스크롤 영역이라 목록 쪽 스크롤을 지정
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('6.0%'), 200, scrollable: list);
    await tester.tap(find.text('6.0%'));
    expect(opened, 4);

    // 자전거를 고르면 그 자전거 기록만으로 비교
    await tester.scrollUntilVisible(find.text('GTR PRO TE 2'), -200, scrollable: list);
    await tester.tap(find.text('GTR PRO TE 2'));
    await tester.pumpAndSettle();
    expect(find.text('라이딩 2회 vs 0회'), findsOneWidget);
    expect(find.text('측정 확인 -13.4%'), findsNothing);
  });
}

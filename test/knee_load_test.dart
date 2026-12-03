import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lifemetrics_app/models/knee_load.dart';
import 'package:lifemetrics_app/models/ride.dart';
import 'package:lifemetrics_app/models/ride_pacing.dart';
import 'package:lifemetrics_app/screens/athlete/riding/ride_detail_screen.dart';
import 'package:lifemetrics_app/services/ride_api.dart';

// 서버 KneeLoadCalculator 응답 모양
Map<String, dynamic> kneeJson({
  double grindPct = 25,
  int z2Cadence = 76,
  bool crankFromFit = false,
  int pedalingSec = 7200,
}) => {
  'crankMm': 172.5,
  'crankFromFit': crankFromFit,
  'refCadence': 85,
  'lowCadence': 70,
  'refForceN': 130,
  'refVelocity': 1.54,
  'pedalingSec': pedalingSec,
  'coastingSec': 600,
  'avgCadence': 78,
  'avgTorqueNm': 18.4,
  'lowCadencePct': 30.0,
  'grindWatts': 158,
  'grindSec': (pedalingSec * grindPct / 100).round(),
  'grindPct': grindPct,
  'byZone': [
    {'zone': 'Z1', 'name': '회복', 'seconds': 1200, 'avgCadence': 72, 'lowCadencePct': 40.0},
    {'zone': 'Z2', 'name': '지구력', 'seconds': 4000, 'avgCadence': z2Cadence, 'lowCadencePct': 20.0},
    {'zone': 'Z3', 'name': '템포', 'seconds': 1970, 'avgCadence': 66, 'lowCadencePct': 70.0},
    {'zone': 'Z4', 'name': '역치', 'seconds': 30, 'avgCadence': 64, 'lowCadencePct': 100.0},
    {'zone': 'Z5', 'name': 'VO2max', 'seconds': 0, 'avgCadence': null, 'lowCadencePct': null},
  ],
  'quadrants': [
    {'quadrant': 'Q1', 'name': 'Q1', 'seconds': 300, 'percent': 4.2},
    {'quadrant': 'Q2', 'name': 'Q2', 'seconds': 1800, 'percent': 25.0},
    {'quadrant': 'Q3', 'name': 'Q3', 'seconds': 3000, 'percent': 41.7},
    {'quadrant': 'Q4', 'name': 'Q4', 'seconds': 2100, 'percent': 29.2},
  ],
};

void main() {
  test('KneeLoad: 파싱 · 판정 · 조언', () {
    final k = KneeLoad.fromJson(kneeJson())!;
    expect(k.quadrantPct, [4.2, 25.0, 41.7, 29.2]);
    expect(k.verdict, '누르기 많음');
    expect(k.shownZones.map((z) => z.zone), ['Z1', 'Z2', 'Z3']); // 1분 미만 · 0초 존은 뺌
    expect(k.advice.any((a) => a.contains('지구력 구간 평균 케이던스가 76rpm')), isTrue);
    expect(k.advice.last, contains('기본값 172.5mm'));

    final good = KneeLoad.fromJson(kneeJson(grindPct: 2, z2Cadence: 88, crankFromFit: true))!;
    expect(good.verdict, '무릎 부담 낮음');
    expect(good.advice, ['세게 밟을 때도 케이던스를 잘 유지했어요. 지금처럼 가볍게 돌리세요.']);
    expect(KneeLoad.fromJson(kneeJson(grindPct: 8))!.verdict, '누르기 조금 있음');

    expect(KneeLoad.fromJson(null), isNull);
    expect(KneeLoad.fromJson(kneeJson(pedalingSec: 300)), isNull); // 10분 미만
    expect(RidePacingData.fromJson({'streams': [], 'kneeLoad': kneeJson()}).kneeLoad, isNotNull);
  });

  testWidgets('라이딩 상세에 무릎 부하 카드 (짧은 라이딩이라 페이싱 카드는 없음)', (tester) async {
    final client = MockClient((req) async {
      final body = switch (req.url.path) {
        '/api/activity/5/summary' => {
          'id': 5,
          'startTime': '2026-11-01T06:00:00Z',
          'totalDistance': 30000.0,
          'movingTime': 3000,
          'hasPower': true,
          'avgPower': 150.0,
        },
        '/api/activity/5/analytics' => {
          'zoneSetting': {'ftp': 210},
          'streams': <Object>[],
          'kneeLoad': kneeJson(),
        },
        '/api/activity/5/segments' => <Object>[],
        _ => <String, Object>{},
      };
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    });
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: RideDetailScreen(
          ride: Ride(id: 5, startTime: DateTime(2026, 11, 1, 6)),
          api: RideApi(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('무릎 부하'), 200);
    expect(find.text('페이싱 점검'), findsNothing);
    expect(find.text('누르기 많음'), findsOneWidget);
    expect(find.text('30분 (25%)'), findsOneWidget);
    expect(find.text('76rpm · 저케 20%'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget); // Q2
  });
}

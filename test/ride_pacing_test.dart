import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lifemetrics_app/models/ride.dart';
import 'package:lifemetrics_app/models/ride_pacing.dart';
import 'package:lifemetrics_app/screens/athlete/riding/ride_detail_screen.dart';
import 'package:lifemetrics_app/services/ride_api.dart';

// 30km/h 로 1km 씩: 처음 60km(2시간)는 power1, 그 뒤 power2. stopAtKm 에선 멈춤(속도 0)
Map<String, dynamic> analytics({
  int ftp = 210,
  int km = 120,
  int power1 = 180,
  int power2 = 120,
  int? stopAtKm,
}) => {
  'zoneSetting': {'ftp': ftp},
  'normalizedPower': 160,
  'streams': [
    for (var k = 0; k <= km; k++)
      {
        'km': k.toDouble(),
        'speed': k == stopAtKm ? 0.0 : 30.0,
        'power': k <= 60 ? power1 : power2,
        'hr': 140,
      },
  ],
};

void main() {
  test('PacingReport: 첫 2시간 · 시간대 · 후반', () {
    final r = PacingReport.from(RidePacingData.fromJson(analytics()))!;
    expect(r.cap, 141); // 210 × 0.67
    expect(r.movingSec, closeTo(4 * 3600, 1e-6));
    expect(r.first2hAvg, closeTo(180, 1e-6));
    expect(r.first2hOverPct, closeTo(100, 1e-6));
    expect(r.verdict, '초반 오버페이스');
    expect(r.hours.map((h) => h.avgPower.round()), [180, 180, 120, 120]);
    expect(r.fadePct, closeTo((120 / 180 - 1) * 100, 1e-6));

    // 상한 아래로 시작하면 잘 눌렀다
    final calm = PacingReport.from(RidePacingData.fromJson(analytics(power1: 130, power2: 130)))!;
    expect(calm.first2hOverPct, 0);
    expect(calm.verdict, '초반을 잘 눌렀어요');
    expect(calm.fadePct, closeTo(0, 1e-6));

    // 멈춘 구간은 시간에서 빠짐
    final stop = PacingReport.from(RidePacingData.fromJson(analytics(stopAtKm: 30)))!;
    expect(stop.movingSec, closeTo(4 * 3600 - 120, 1e-6));

    // 1시간 미만 · FTP 없음 · 파워 없음이면 없음
    expect(PacingReport.from(RidePacingData.fromJson(analytics(km: 20))), isNull);
    expect(PacingReport.from(RidePacingData.fromJson({'streams': analytics()['streams']})), isNull);
    expect(PacingReport.from(RidePacingData.fromJson(const {'streams': []})), isNull);
  });

  testWidgets('라이딩 상세에 페이싱 점검 카드', (tester) async {
    final client = MockClient((req) async {
      final body = switch (req.url.path) {
        '/api/activity/9/summary' => {
          'id': 9,
          'startTime': '2026-11-01T06:00:00Z',
          'totalDistance': 120000.0,
          'movingTime': 14400,
          'hasPower': true,
          'avgPower': 150.0,
        },
        '/api/activity/9/analytics' => analytics(),
        '/api/activity/9/segments' => <Object>[],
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
          ride: Ride(id: 9, startTime: DateTime(2026, 11, 1, 6)),
          api: RideApi(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('페이싱 점검'), 200);
    expect(find.text('초반 오버페이스'), findsOneWidget);
    expect(find.text('초반 상한 141W (FTP 210W 의 67%)'), findsOneWidget);
    expect(find.text('120분 (100%)'), findsOneWidget);
  });
}

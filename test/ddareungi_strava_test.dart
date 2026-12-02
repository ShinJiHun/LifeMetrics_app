import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lifemetrics_app/models/ddareungi_strava.dart';
import 'package:lifemetrics_app/screens/athlete/riding/ddareungi_strava_screen.dart';
import 'package:lifemetrics_app/services/ddareungi_api.dart';

Map<String, dynamic> ride(String status, int id, {String? rent, String? ret}) => {
  'status': status,
  'stravaId': id,
  'activityId': status == 'saved' || status == 'replaced' ? 900 + id : null,
  'name': '따릉이 출근',
  'rentStation': rent,
  'returnStation': ret,
  'startTime': '2026-11-30T08:12:03',
  'endTime': '2026-11-30T08:40:10',
  'distanceKm': 5.2,
  'durationMin': 28,
  'calories': 140,
  'caloriesSource': status == 'preview' ? null : 'met',
  'avgHeartRate': 118,
  'hasRoute': true,
};

void main() {
  test('DdareungiStravaResult.fromJson', () {
    final r = DdareungiStravaResult.fromJson({
      'gears': ['따릉이'],
      'scanned': 42,
      'rides': [
        ride('preview', 1, rent: '여의도역', ret: '국회의사당'),
        ride('replace', 2),
        ride('duplicate', 3),
      ],
    });
    expect(r.scanned, 42);
    expect(r.newCount, 1);
    expect(r.replaceCount, 1);
    expect(r.savedCount, 0);
    expect(r.rides.first.title, '여의도역 → 국회의사당');
    expect(r.rides[1].title, '따릉이 출근');
    expect(r.rides[1].statusLabel, '캡처 기록 교체');
    expect(r.rides.first.startTime, DateTime(2026, 11, 30, 8, 12, 3));
    expect(DdareungiStravaResult.fromJson(const {}).rides, isEmpty);
  });

  testWidgets('찾기 → 미리보기 → 가져오기', (tester) async {
    final calls = <Uri>[];
    final client = MockClient((req) async {
      calls.add(req.url);
      expect(req.method, 'POST');
      final dry = req.url.queryParameters['dryRun'] == 'true';
      final body = {
        'gears': ['따릉이'],
        'scanned': 12,
        'rides': dry
            ? [ride('preview', 1), ride('replace', 2), ride('duplicate', 3)]
            : [ride('saved', 1), ride('replaced', 2), ride('duplicate', 3)],
      };
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    });

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: DdareungiStravaScreen(api: DdareungiApi(client: client)),
      ),
    );

    await tester.tap(find.text('최근 7일'));
    await tester.pump();
    await tester.tap(find.text('찾기'));
    await tester.pumpAndSettle();

    expect(calls.single.path, '/api/ddareungi/strava/import');
    expect(calls.single.queryParameters['days'], '7');
    expect(calls.single.queryParameters['dryRun'], 'true');
    expect(find.text('Strava 활동 12건 확인 · 장비: 따릉이'), findsOneWidget);
    expect(find.text('추가 예정'), findsOneWidget);
    expect(find.text('이미 있음'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('1건 추가 · 1건 교체'), 200);
    await tester.tap(find.text('1건 추가 · 1건 교체'));
    await tester.pumpAndSettle();

    expect(calls.last.queryParameters['dryRun'], 'false');
    expect(find.text('추가함'), findsOneWidget);
    expect(find.text('교체함'), findsOneWidget);
    expect(find.text('따릉이 기록 2건을 가져왔어요'), findsOneWidget);
    expect(find.text('완료'), findsOneWidget);
  });

  testWidgets('서버 안내 문구(없음 · 키 없음)를 보여 줌', (tester) async {
    final client = MockClient(
      (_) async => http.Response.bytes(
        utf8.encode(jsonEncode({'gears': [], 'scanned': 0, 'rides': [], 'message': 'Strava 키가 서버에 설정되지 않았습니다'})),
        200,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: DdareungiStravaScreen(api: DdareungiApi(client: client))),
    );
    await tester.tap(find.text('찾기'));
    await tester.pumpAndSettle();
    expect(find.text('Strava 키가 서버에 설정되지 않았습니다'), findsOneWidget);
    expect(find.textContaining('건 추가'), findsNothing);
  });
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lifemetrics_app/models/power_profile.dart';
import 'package:lifemetrics_app/models/rando_goal.dart';
import 'package:lifemetrics_app/models/rando_goal_prefs.dart';
import 'package:lifemetrics_app/models/training_goal.dart';
import 'package:lifemetrics_app/models/randonneuring.dart';
import 'package:lifemetrics_app/models/ride.dart';
import 'package:lifemetrics_app/models/training_load.dart';
import 'package:lifemetrics_app/screens/athlete/riding/ride_analysis_screen.dart';
import 'package:lifemetrics_app/services/power_api.dart';
import 'package:lifemetrics_app/services/randonneuring_api.dart';
import 'package:lifemetrics_app/services/ride_api.dart';

// 서버 PowerProfileService.Profile 응답을 줄인 것
Map<String, dynamic> profileJson() => {
  'meterSince': '2026-03-21',
  'rideCount': 42,
  'totalHours': 120.5,
  'totalKm': 3456.7,
  'weightKg': 72.0,
  'ftpSetting': 220,
  'ftpSettingEstimated': false,
  'estimatedFtp': 228,
  'recentEstimatedFtp': 215,
  'curve': [
    for (final (s, l, w, r) in [
      (5, '5초', 820, 760),
      (60, '1분', 410, 0),
      (300, '5분', 290, 270),
      (1200, '20분', 240, 226),
      (3600, '1시간', 210, 200),
    ])
      {
        'seconds': s,
        'label': l,
        'watts': w,
        'wkg': (w / 72 * 100).round() / 100,
        'activityId': 100 + s,
        'date': '2026-10-0${s % 9 + 1}',
        'name': '남산 업힐',
        'recentWatts': r,
      },
  ],
  'riderType': {
    'type': 'tt',
    'label': 'TT·지구력형',
    'description': '역치 파워를 오래 유지하는 능력이 상대적으로 가장 강합니다.',
    'scores': [
      {'key': '5s', 'label': '스프린트(5초)', 'wkg': 11.39, 'score': 38},
      {'key': '20m', 'label': 'FTP', 'wkg': 3.17, 'score': 52},
    ],
  },
  'zones': [
    for (final (i, z) in ['회복', '지구력', '템포', '역치', 'VO2max', '무산소', '신경근'].indexed)
      {
        'zone': 'Z${i + 1}',
        'label': z,
        'fromW': i * 40,
        'toW': i == 6 ? null : i * 40 + 39,
        'seconds': 3600 * (7 - i),
        'pct': [35.0, 25.0, 15.0, 10.0, 8.0, 5.0, 2.0][i],
      },
  ],
  'durability': {
    'bands': [
      {'label': '0~1000kJ', 'fromKj': 0, 'best5m': 290, 'best20m': 240},
      {'label': '4000kJ 이후', 'fromKj': 4000, 'best5m': 0, 'best20m': 0},
    ],
    'retention5mPct': 88,
    'retention20mPct': 91,
    'avgFadePct': -6.5,
    'longRides': [
      {
        'activityId': 777,
        'name': '서울 200 브레베',
        'date': '2026-10-12',
        'km': 205.3,
        'hours': 8.2,
        'np': 168,
        'kj': 4520,
        'fadePct': -8.1,
        'hrDriftPct': 6,
        'hourly': [
          for (var h = 1; h <= 8; h++)
            {'hour': h, 'power': 180 - h * 3, 'hr': h == 4 ? null : 130 + h},
        ],
      },
    ],
  },
};

Ride ride(DateTime start, double? power, int seconds) => Ride(
  id: start.day,
  startTime: start,
  avgPower: power,
  movingSeconds: seconds,
);

void main() {
  // 랜도너 목표 탭이 고른 값을 폰에 저장함
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('RandoGoalPrefs: 저장 → 다시 읽기, 이상한 값은 무시', () async {
    expect(await RandoGoalPrefs.load(), isNull);
    await const RandoGoalPrefs(
      goal: RandoGoal.b600,
      restHours: 6.5,
      event: null,
    ).copyWith(event: DateTime(2027, 4, 15)).save();
    final p = await RandoGoalPrefs.load();
    expect(p!.goal, RandoGoal.b600);
    expect(p.restHours, 6.5);
    expect(p.event, DateTime(2027, 4));

    SharedPreferences.setMockInitialValues({'rando_goal_prefs': '{"distanceKm":250}'});
    expect(await RandoGoalPrefs.load(), isNull);
    SharedPreferences.setMockInitialValues({'rando_goal_prefs': '{"distanceKm":200,"restHours":99}'});
    expect((await RandoGoalPrefs.load())!.restHours, closeTo(13.5 * 0.4, 1e-9)); // 슬라이더 끝으로
  });

  test('TrainingGoal.fromView', () {
    expect(TrainingGoal.fromView({'goal': null}), isNull);
    final g = TrainingGoal.fromView({
      'goal': {
        'focus': 'FTP',
        'startDate': '2026-12-01',
        'targetDate': '2027-03-01',
        'weeklyHours': 6.0,
        'startFtp': 210,
        'targetFtp': 230,
        'startWeight': 84.5,
        'targetWeight': 78.0,
        'targetCadence': 90,
        'notes': ' 로라방 주 2회 ',
      },
    })!;
    expect(g.summary, 'FTP 210→230W · 체중 84.5→78kg · 케이던스 90rpm · 주 6시간 · 2027-03-01 까지');
    expect(g.notes, '로라방 주 2회');
  });

  test('PowerProfile.fromJson', () {
    final p = PowerProfile.fromJson(profileJson());
    expect(p.rideCount, 42);
    expect(p.curve.length, 5);
    expect(p.curve[1].recentWatts, 0);
    expect(p.curve.first.date, DateTime(2026, 10, 6));
    expect(p.riderType.scores.last.score, 52);
    expect(p.zones.last.toW, isNull);
    expect(p.zones.last.range, '240W+');
    expect(p.zones.first.range, '0–39W');
    expect(p.durability.longRides.single.hourly[3].hr, isNull);
    expect(p.estimatedFtpWkg, closeTo(3.1667, 1e-3)); // 그날 체중이 없으면 현재 체중

    // 서버가 그날 체중을 주면 추정 FTP W/kg 도 그 체중으로
    final dated = profileJson();
    (dated['curve'] as List)[3]['weightKg'] = 80.0; // 20분
    final p2 = PowerProfile.fromJson(dated);
    expect(p2.curve[3].weightKg, 80.0);
    expect(p2.estimatedFtpWkg, closeTo(228 / 80, 1e-9));

    // 빈 응답도 터지지 않음
    final empty = PowerProfile.fromJson(const {});
    expect(empty.curve, isEmpty);
    expect(empty.riderType.type, 'unknown');
  });

  test('estimateTss: 평균 파워 = FTP 로 1시간이면 100', () {
    expect(estimateTss(ride(DateTime(2026, 11, 1), 200, 3600), 200), closeTo(100, 1e-9));
    expect(estimateTss(ride(DateTime(2026, 11, 1), 100, 7200), 200), closeTo(50, 1e-9));
    expect(estimateTss(ride(DateTime(2026, 11, 1), null, 3600), 200), isNull);
    expect(estimateTss(ride(DateTime(2026, 11, 1), 200, 3600), 0), isNull);

    // NP 가 있으면 NP 로
    final withNp = Ride(
      id: 1,
      startTime: DateTime(2026, 11, 1),
      avgPower: 150,
      normalizedPower: 200,
      movingSeconds: 3600,
    );
    expect(loadPower(withNp), 200);
    expect(estimateTss(withNp, 200), closeTo(100, 1e-9));
  });

  test('Ride.fromJson: NP, 파워미터 없는 기록은 버림', () {
    Map<String, dynamic> j(bool hasPower) => {
      'id': 1,
      'startTime': '2026-11-28T19:00:00Z',
      'avgPower': 150.0,
      'normalizedPower': 172.4,
      'hasPower': hasPower,
    };
    expect(Ride.fromJson(j(true)).normalizedPower, 172.4);
    expect(Ride.fromJson(j(false)).normalizedPower, isNull);
  });

  test('trainingLoad: 지수 평균과 전날 기준 컨디션', () {
    final days = trainingLoad(
      [
        ride(DateTime(2026, 11, 1, 9), 200, 3600), // TSS 100
        ride(DateTime(2026, 11, 1, 18), 200, 3600), // 같은 날 합산 → 200
      ],
      200,
      from: DateTime(2026, 10, 31),
      to: DateTime(2026, 11, 3, 15),
    );
    expect(days.length, 4);
    expect(days[0].tss, 0);
    expect(days[1].day, DateTime(2026, 11, 1));
    expect(days[1].tss, closeTo(200, 1e-9));
    expect(days[1].ctl, closeTo(200 / 42, 1e-9));
    expect(days[1].atl, closeTo(200 / 7, 1e-9));
    expect(days[1].tsb, 0); // 그날 라이딩은 다음 날 컨디션에 반영
    expect(days[2].tsb, closeTo(200 / 42 - 200 / 7, 1e-9));
    expect(days[2].ctl, lessThan(days[1].ctl));
  });

  test('LoadCondition 구간', () {
    expect(LoadCondition.of(30), LoadCondition.detraining);
    expect(LoadCondition.of(10), LoadCondition.fresh);
    expect(LoadCondition.of(0), LoadCondition.neutral);
    expect(LoadCondition.of(-20), LoadCondition.productive);
    expect(LoadCondition.of(-40), LoadCondition.overload);
  });


  Map<String, dynamic> brevet(int id, String date, int km, {bool ok = true}) => {
    'id': id,
    'eventDate': date,
    'eventType': 'BREVET',
    'eventName': '브레베 $km',
    'distanceKm': km,
    'status': ok ? 'FINISHED' : 'DNF',
  };

  test('RandoGoal: ACP 제한 시간과 필요한 주행 속도', () {
    expect(RandoGoal.values.map((g) => g.limitHours), [13.5, 20, 27, 40, 75, 90]);
    expect(RandoGoal.b200.limitLabel, '13시간 30분');
    expect(RandoGoal.b600.limitLabel, '40시간');
    expect(RandoGoal.b1200.requiredMovingSpeed(20), closeTo(1200 / 70, 1e-9));
    expect(RandoGoal.b200.requiredMovingSpeed(13.5), 200); // 남는 시간이 없어도 1시간으로
  });

  test('pbpQualifyingFrom: 다음 PBP 전해 11월부터', () {
    expect(pbpQualifyingFrom(DateTime(2026, 11, 30)), DateTime(2026, 11, 1));
    expect(pbpQualifyingFrom(DateTime(2027, 5, 1)), DateTime(2026, 11, 1));
    expect(pbpQualifyingFrom(DateTime(2027, 10, 1)), DateTime(2030, 11, 1));
  });

  test('randoChecks: 내 기록과 목표 비교', () {
    final p = PowerProfile.fromJson(profileJson());
    final results = [
      for (final (i, (d, km)) in [
        ('2026-11-08', 203),
        ('2027-03-14', 305),
        ('2027-04-12', 402),
        ('2026-06-01', 610), // 자격 기간 전
      ].indexed)
        RandoResult.fromJson(brevet(i, d, km)),
    ];
    final checks = randoChecks(
      goal: RandoGoal.b1200,
      restHours: 20,
      profile: p,
      ctl: 50,
      results: results,
      now: DateTime(2027, 5, 1),
    );
    String mine(String title) => checks.firstWhere((c) => c.title == title).mine;
    CheckStatus status(String title) =>
        checks.firstWhere((c) => c.title == title).status;

    // 장거리 1회: 205.3km / 8.2h = 25.0 km/h, 필요 1200/70 = 17.1
    expect(mine('장거리 주행 속도'), '25.0 km/h');
    expect(status('장거리 주행 속도'), CheckStatus.met);
    // NP 168 / FTP 220 = 0.76 > 0.62 + 0.05
    expect(mine('장거리 강도 (IF)'), '0.76');
    expect(status('장거리 강도 (IF)'), CheckStatus.short);
    expect(mine('후반 파워 유지'), '-8.1%');
    expect(status('후반 파워 유지'), CheckStatus.close);
    expect(status('심박 드리프트'), CheckStatus.close); // +6 vs 5
    expect(status('피로 저항 (2000kJ 후 5분)'), CheckStatus.met); // 88 vs 85
    expect(status('체력 (CTL)'), CheckStatus.close); // 50 vs 60
    expect(mine('가장 긴 완주'), '610km');
    expect(mine('PBP 자격 시리즈'), '200✓ · 300✓ · 400✓ · 600');
    expect(status('PBP 자격 시리즈'), CheckStatus.close);

    // 200km 목표엔 가장 긴 완주 · 시리즈 항목이 없음
    final short = randoChecks(
      goal: RandoGoal.b200,
      restHours: 1.5,
      profile: p,
      ctl: null,
      results: const [],
      now: DateTime(2027, 5, 1),
    );
    expect(short.map((c) => c.title), isNot(contains('가장 긴 완주')));
    expect(short.firstWhere((c) => c.title == '체력 (CTL)').status, CheckStatus.noData);
  });

  testWidgets('라이딩 분석: 네 탭', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final requested = <String>[];
    final client = MockClient((req) async {
      requested.add(req.url.path);
      final body = switch (req.url.path) {
        '/api/power/profile' => profileJson(),
        '/api/randonneuring/results' => {
          'items': [brevet(1, '2026-11-08', 203)],
        },
        '/api/activity/list' => [
          {
            'id': 9,
            'name': '한강 저녁',
            'startTime': '2026-11-28T19:00:00Z',
            'totalDistance': 40000.0,
            'movingTime': 5400,
            'avgPower': 165.0,
            'hasPower': true,
          },
        ],
        _ => throw StateError('unexpected ${req.url}'),
      };
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: RideAnalysisScreen(
          powerApi: PowerApi(client: client),
          rideApi: RideApi(client: client),
          randoApi: RandonneuringApi(client: client),
          now: DateTime(2026, 11, 30),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TT·지구력형'), findsOneWidget);
    expect(find.text('228 W'), findsOneWidget);
    expect(find.text('추정 FTP 가 8W 높아요'), findsOneWidget);
    expect(requested, ['/api/power/profile']); // 훈련 부하 탭을 열기 전엔 목록을 안 받음

    await tester.tap(find.text('존 · 지구력'));
    await tester.pumpAndSettle();
    expect(find.text('VO2max'), findsOneWidget);
    expect(find.text('35%'), findsOneWidget);

    await tester.tap(find.text('훈련 부하'));
    await tester.pumpAndSettle();
    expect(requested.last, '/api/activity/list');
    expect(find.text('오늘 컨디션'), findsOneWidget);
    expect(find.text('한강 저녁'), findsOneWidget);
    expect(find.text('TSS 84'), findsOneWidget); // 1.5h × (165/220)² × 100

    await tester.ensureVisible(find.text('랜도너 목표'));
    await tester.tap(find.text('랜도너 목표'));
    await tester.pumpAndSettle();
    expect(find.text('1,200km · 제한 90시간'), findsOneWidget);
    expect(find.text('17.1 km/h'), findsOneWidget); // 1200km / (90 - 20)h

    await tester.tap(find.text('200km'));
    await tester.pumpAndSettle();
    expect(find.text('200km · 제한 13시간 30분'), findsOneWidget);
    expect(find.text('16.7 km/h'), findsOneWidget); // 200km / (13.5 - 1.5)h
  });

  testWidgets('파워 기록이 없으면 안내', (tester) async {
    final client = MockClient(
      (_) async => http.Response(jsonEncode({'rideCount': 0, 'curve': []}), 200),
    );
    await tester.pumpWidget(
      MaterialApp(home: RideAnalysisScreen(powerApi: PowerApi(client: client))),
    );
    await tester.pumpAndSettle();
    expect(find.text('파워미터 기록이 없어요'), findsOneWidget);
  });
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lifemetrics_app/models/coach_prompt.dart';
import 'package:lifemetrics_app/models/rando_goal.dart';
import 'package:lifemetrics_app/models/training_goal.dart';
import 'package:lifemetrics_app/screens/athlete/riding/winter_coach_screen.dart';
import 'package:lifemetrics_app/services/athlete_coach_api.dart';

const _checks = [
  TargetCheck(
    title: '장거리 강도 (IF)',
    mine: '0.76',
    target: '0.62 이하',
    status: CheckStatus.short,
  ),
  TargetCheck(
    title: '체력 (CTL)',
    mine: '50',
    target: '60 이상 (대회 전)',
    status: CheckStatus.close,
  ),
];

void main() {
  test('nextMarch: 오늘 이후 처음 오는 3월', () {
    expect(nextMarch(DateTime(2026, 11, 30)), DateTime(2027, 3));
    expect(nextMarch(DateTime(2027, 2, 10)), DateTime(2027, 3));
    expect(nextMarch(DateTime(2027, 3, 5)), DateTime(2028, 3));
  });

  test('winterCoachPrompt: 목표 · 비교 결과 · 고른 항목만', () {
    final all = winterCoachPrompt(
      goal: RandoGoal.b1200,
      restHours: 20,
      checks: _checks,
      event: DateTime(2027, 3),
      focus: {...CoachFocus.values},
      today: DateTime(2026, 11, 30),
    );
    expect(all, contains('2027년 3월 1200km 브레베(제한 90시간)'));
    expect(all, contains('약 13주')); // 11/30 → 3/1 은 91일
    expect(all, contains('17.1 km/h'));
    expect(all, contains('- 장거리 강도 (IF): 내 기록 0.76 / 목표 0.62 이하 → 부족'));
    expect(all, contains('1. 라이딩 페이싱'));
    expect(all, contains('3. 식단 · 웨이트'));
    expect(all, contains('4. 동계 계획'));

    final ridingOnly = winterCoachPrompt(
      goal: RandoGoal.b200,
      restHours: 1.5,
      checks: _checks,
      event: DateTime(2027, 3),
      focus: {CoachFocus.riding},
      today: DateTime(2026, 11, 30),
    );
    expect(ridingOnly, contains('제한 13시간 30분'));
    expect(ridingOnly, contains('1.5시간'));
    expect(ridingOnly, isNot(contains('식단 · 웨이트:')));
    expect(ridingOnly, contains('2. 동계 계획'));
    expect(ridingOnly, isNot(contains('웹에 잡아 둔 훈련 목표')));

    final withGoal = winterCoachPrompt(
      goal: RandoGoal.b1200,
      restHours: 20,
      checks: _checks,
      event: DateTime(2027, 3),
      focus: {CoachFocus.riding},
      today: DateTime(2026, 11, 30),
      trainingGoal: TrainingGoal(
        focus: 'FTP',
        targetDate: DateTime(2027, 3, 1),
        targetFtp: 230,
        startFtp: 210,
      ),
    );
    expect(withGoal, contains('웹에 잡아 둔 훈련 목표(FTP): FTP 210→230W · 2027-03-01 까지'));
  });

  testWidgets('동계 코칭: 질문 보내고 이어서 묻기', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final client = MockClient((req) async {
      expect(req.url.path, '/api/athlete/chat');
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      sent.add(body);
      final reply = sent.length == 1 ? '평지는 150~170W, 케이던스 85~95 로 가세요.' : '로라방은 화 · 목으로 나눠요.';
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'reply': reply,
            'toolCalls': [
              {'name': 'get_body_records', 'input': {}, 'error': false},
              {'name': 'get_daily_summaries', 'input': {}, 'error': false},
            ],
            'sessionId': 7,
          }),
        ),
        200,
      );
    });

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: WinterCoachScreen(
          goal: RandoGoal.b1200,
          restHours: 20,
          checks: _checks,
          today: DateTime(2026, 11, 30),
          api: AthleteCoachApi(client: client),
        ),
      ),
    );

    expect(find.text('2027년 3월'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('코칭 받기'), 200);
    await tester.tap(find.text('코칭 받기'));
    await tester.pumpAndSettle();

    expect(find.text('평지는 150~170W, 케이던스 85~95 로 가세요.'), findsOneWidget);
    expect(find.text('조회한 기록: 체성분 · 식단 · 하루 요약'), findsOneWidget);
    expect(find.text('동계 코칭 요청 · 1200km · 2027년 3월'), findsOneWidget);
    expect(sent.single['sessionId'], isNull);
    expect((sent.single['messages'] as List).single['role'], 'user');

    await tester.enterText(find.byType(TextField), '로라방 주 2회면?');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();

    expect(find.text('로라방은 화 · 목으로 나눠요.'), findsOneWidget);
    expect(sent.last['sessionId'], 7);
    expect(
      [for (final m in sent.last['messages'] as List) m['role']],
      ['user', 'assistant', 'user'],
    );
  });
}

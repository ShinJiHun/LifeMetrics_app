import 'rando_goal.dart';
import 'training_goal.dart';

// 동계 코칭에서 무엇을 봐 달라고 할지
enum CoachFocus {
  riding('라이딩 페이싱', '케이던스 · 파워'),
  body('체형', '체중 · 근육량'),
  habits('식단 · 웨이트', '삼성헬스 · 웨이트 기록');

  const CoachFocus(this.label, this.detail);

  final String label;
  final String detail;
}

// 오늘 이후 처음 오는 3월 (12월이면 내년 3월, 2월이면 올해 3월)
DateTime nextMarch(DateTime today) =>
    DateTime(today.month >= 3 ? today.year + 1 : today.year, 3);

// 애슐리트 코치(/api/athlete/chat)에게 보낼 첫 질문.
// 코치는 도구로 라이딩 · 체성분 · 하루 식단 요약 · 웨이트 · 치료 기록을 직접 조회하므로,
// 여기엔 목표와 앱이 계산한 비교 결과, 그리고 무엇을 어떤 형식으로 답할지만 담음
String winterCoachPrompt({
  required RandoGoal goal,
  required double restHours,
  required List<TargetCheck> checks,
  required DateTime event,
  required Set<CoachFocus> focus,
  required DateTime today,
  TrainingGoal? trainingGoal,
}) {
  final weeks = (DateTime(event.year, event.month).difference(today).inDays / 7)
      .floor()
      .clamp(0, 999);
  String status(CheckStatus s) => switch (s) {
    CheckStatus.met => '달성',
    CheckStatus.close => '근접',
    CheckStatus.short => '부족',
    CheckStatus.noData => '기록 없음',
  };
  final speed = goal.requiredMovingSpeed(restHours).toStringAsFixed(1);
  final rest = restHours == restHours.roundToDouble()
      ? '${restHours.round()}'
      : restHours.toStringAsFixed(1);

  final b = StringBuffer()
    ..writeln('${event.year}년 ${event.month}월 ${goal.distanceKm}km 브레베(제한 ${goal.limitLabel})를 목표로 '
        '이번 겨울 동계 시즌을 준비하려고 해요. 오늘은 ${today.year}년 ${today.month}월 ${today.day}일이고 대회까지 약 $weeks주 남았어요.')
    ..writeln('쉬는 시간(수면 · 보급)을 $rest시간으로 잡으면 평균 주행 속도 $speed km/h 가 필요해요.');
  if (trainingGoal != null) {
    b.writeln('웹에 잡아 둔 훈련 목표(${trainingGoal.focus}): ${trainingGoal.summary}'
        '${trainingGoal.notes?.isNotEmpty == true ? ' — 메모: ${trainingGoal.notes}' : ''}');
  }
  b
    ..writeln()
    ..writeln('앱이 계산한 목표 대비 내 기록 (목표치는 앱이 정한 참고값):');
  for (final c in checks) {
    b.writeln('- ${c.title}: 내 기록 ${c.mine} / 목표 ${c.target} → ${status(c.status)}');
  }
  b
    ..writeln()
    ..writeln('기록을 새로 조회해서 아래를 근거와 함께 알려 주세요. 이번 답은 항목별로 짧은 목록을 써서 평소보다 조금 길어도 괜찮아요.');

  var n = 0;
  if (focus.contains(CoachFocus.riding)) {
    b.writeln(
      '${++n}. 라이딩 페이싱: 이 거리에서 평지 · 오르막 · 후반(마지막 1/4)에 각각 지킬 파워(W 와 FTP 대비 %)와 케이던스 범위. '
      '치료 · 부상 기록이 있으면 무릎에 부담이 덜 가는 쪽으로 반영하고, 최근 장거리 기록에서 고칠 습관이 보이면 짚어 주세요.',
    );
  }
  if (focus.contains(CoachFocus.body)) {
    b.writeln(
      '${++n}. 체형: 한국 브레베 코스처럼 오르막이 많은 지형에 맞게, 최근 체성분 추이(체중 · 골격근량 · 체지방)를 보고 '
      '대회까지 현실적인 체중 · 근육량 방향과 속도. 근육은 지키면서 줄이는 쪽으로, 무리한 감량은 빼고요.',
    );
  }
  if (focus.contains(CoachFocus.habits)) {
    b.writeln(
      '${++n}. 식단 · 웨이트: 최근 4~8주 하루 요약(섭취 · 탄단지 · 빠진 끼니)과 웨이트 세션을 보고 '
      '지금 잘하고 있는 것과, 더 꾸준히 해야 할 것 · 바꿔야 할 것. 라이딩하는 날과 쉬는 날을 나눠서요.',
    );
  }
  b.writeln(
    '${++n}. 동계 계획: 대회까지 남은 기간을 단계(기초 · 빌드 · 테이퍼)로 나눠, 주별로 라이딩 · 웨이트 · 회복을 어떻게 배치할지 '
    '그리고 가장 먼저 시작할 한 가지.',
  );
  return b.toString().trimRight();
}

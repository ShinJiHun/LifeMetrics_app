import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lifemetrics_app/models/bike.dart';
import 'package:lifemetrics_app/models/gear_map.dart';
import 'package:lifemetrics_app/screens/athlete/gear/gear_map_screen.dart';

const _gusto = Bike(
  id: 6,
  name: 'GTR PRO TE',
  speeds: 12,
  chainringOuter: 50,
  chainringInner: 34,
  cassetteLabel: '11-34T',
);

GearUsage _u(int f, int r, double sec, double kmh, {String terrain = 'FLAT'}) => GearUsage(
  front: f,
  rear: r,
  terrain: terrain,
  durationSec: sec,
  distanceM: sec * kmh / 3.6,
);

final _usage = [
  _u(50, 17, 3600, 24), // 63rpm — 누르기
  _u(34, 17, 3600, 22), // 86rpm
  _u(50, 11, 3600, 30), // 내리막 기어라 평지 판단에서 뺌
  _u(34, 30, 600, 10, terrain: 'UPHILL'),
];

void main() {
  test('GearMap: 카세트 구성 · 상황 구간 · 가민 번호 · 추천', () {
    final m = GearMap.of(_gusto, _usage)!;
    expect(m.fronts, [50, 34]);
    expect(m.rears, [34, 30, 27, 24, 21, 19, 17, 15, 14, 13, 12, 11]);

    expect(m.rpm(50, 17, 22), closeTo(58.4, 0.1));
    expect(m.kmhAt(34, 17), closeTo(21.8, 0.1));

    expect(m.zone(34, 34), GearZone.climb);
    expect(m.zone(34, 27), GearZone.hill);
    expect(m.zone(34, 17), GearZone.cruise);
    expect(m.zone(34, 15), GearZone.fast);
    expect(m.zone(50, 17), GearZone.tail);
    expect(m.zone(50, 15), GearZone.down);
    expect(m.zone(34, 12), GearZone.avoid);
    expect(m.zone(50, 30), GearZone.avoid);
    expect(m.zone(50, 27), GearZone.cruise); // 양 끝 2장만 피함 — 50×27 은 85rpm 에 약 20km/h
    expect(m.zone(50, 24), GearZone.cruise);

    expect(m.frontPosition(34), 1);
    expect(m.frontPosition(50), 2);
    expect(m.rearPosition(34), 1);
    expect(m.rearPosition(17), 7);
    expect(m.rearPosition(11), 12);

    expect(m.bestFor(16), (34, 24));
    expect(m.bestFor(22), (34, 17));
    expect(m.bestFor(33), (50, 17));

    // 평지 체인링 선택: 그 체인링으로 78~98rpm 이 나오면 그쪽, 아니면 전체에서
    expect(m.flatFront, 50); // 평지 50T 2시간 > 34T 1시간
    expect(m.bestFor(22, prefer: 50), (50, 27));
    expect(m.bestFor(26, prefer: 50), (50, 21));
    expect(m.bestFor(22, prefer: 34), (34, 17));
    expect(m.bestFor(10, prefer: 50), (34, 34));
    final (light, heavy, v1, v2) = m.flatRange(50)!;
    expect((light, heavy), (27, 19));
    expect(v1, closeTo(20.2, 0.1));
    expect(v2, closeTo(28.7, 0.1));

    expect(m.flatLowShare, closeTo(0.5, 1e-9));
    expect(m.topFlat().first.$1, (50, 17));
  });

  test('GearMap: 카세트 표기가 없으면 기록의 톱니로, 아무것도 없으면 null', () {
    const marion = Bike(id: 2, name: '마리온', chainringOuter: 43, chainringInner: 30);
    final m = GearMap.of(marion, [_u(43, 21, 3600, 22), _u(30, 36, 600, 9), _u(43, 15, 1200, 28)])!;
    expect(m.rears, [36, 21, 15]);
    expect(GearMap.parseCassette('10-36T'), (10, 36));
    expect(GearMap.of(const Bike(id: 3, name: '빈 자전거'), const []), isNull);
  });

  testWidgets('기어 지도 화면: 평지 체인링 선택 · 상황 칩 · 평지 습관', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: GearMapScreen(title: 'GTR PRO TE', map: GearMap.of(_gusto, _usage)!, color: Colors.teal, bikeId: 6),
      ),
    );
    await tester.pumpAndSettle();
    // 평지에서 아우터를 더 많이 써서 아우터 위주로 시작
    expect(find.text('50 × 27'), findsOneWidget);
    expect(find.text('93 rpm'), findsOneWidget);
    expect(find.text('평지는 50×27~19T · 85rpm 에 20~29km/h. 이 범위를 벗어나면 다른 체인링으로 바꿔요.'), findsOneWidget);

    await tester.tap(find.text('평지 이너(34T) 위주'));
    await tester.pumpAndSettle();
    expect((await SharedPreferences.getInstance()).getInt('gear_map_flat_front_6'), 34);
    expect(find.text('34 × 17'), findsOneWidget);
    expect(find.text('86 rpm'), findsOneWidget);
    expect(find.text('가민 표시: 앞 1 · 뒤 7 (뒤는 가장 큰 톱니가 1)'), findsOneWidget);
    expect(find.text('평지 시간의 50% 를 75rpm 미만이 되는 기어로 탔어요'), findsOneWidget);
    expect(find.text('24.0km/h → 64rpm'), findsOneWidget);

    await tester.tap(find.text('오르막'));
    await tester.pumpAndSettle();
    expect(find.text('34 × 24'), findsOneWidget);
    expect(find.text('16 km/h'), findsOneWidget);
  });
}

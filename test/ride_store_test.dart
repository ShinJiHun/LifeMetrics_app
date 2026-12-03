import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:lifemetrics_app/services/api_client.dart';
import 'package:lifemetrics_app/services/power_api.dart';
import 'package:lifemetrics_app/services/ride_api.dart';
import 'package:lifemetrics_app/services/ride_store.dart';

// 서버 흉내: 라이딩 목록(최신순 page · size, startDate~endDate) · 수 · 파워 프로필
class _FakeServer {
  final rides = <Map<String, dynamic>>[];
  final listQueries = <Map<String, String>>[];
  int profileCalls = 0;

  void add(int id, String start, {String? name}) => rides.add({
    'id': id,
    'name': name,
    'startTime': '${start}Z',
    'totalDistance': 50000.0,
    'movingTime': 7200,
    'avgPower': 150.0,
    'normalizedPower': 165.0,
    'hasPower': true,
  });

  late final client = MockClient((req) async {
    final q = req.url.queryParameters;
    Object body;
    switch (req.url.path) {
      case '/api/activity/list':
        listQueries.add(q);
        var list = [...rides]
          ..sort((a, b) => (b['startTime'] as String).compareTo(a['startTime'] as String));
        if (q['startDate'] != null && q['endDate'] != null) {
          final from = q['startDate']!;
          list = list.where((r) => (r['startTime'] as String).compareTo(from) >= 0).toList();
        }
        final page = int.parse(q['page'] ?? '0'), size = int.parse(q['size'] ?? '5');
        body = list.skip(page * size).take(size).toList();
      case '/api/activity/count':
        body = rides.length;
      case '/api/power/profile':
        profileCalls++;
        body = {'rideCount': rides.length, 'estimatedFtp': 200 + profileCalls, 'curve': []};
      default:
        return http.Response('not found', 404);
    }
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  });
}

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory dir;
  late _FakeServer server;
  late DateTime now;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ride_store_test');
    server = _FakeServer()
      ..add(1, '2026-11-01T08:00:00')
      ..add(2, '2026-11-15T07:30:00')
      ..add(3, '2026-11-20T18:00:00');
    now = DateTime(2026, 11, 30, 12);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  RideStore store({String srv = 'dev'}) => RideStore(
    dbFactory: databaseFactoryFfi,
    dbPath: p.join(dir.path, 'cache.db'),
    rideApi: RideApi(client: server.client),
    powerApi: PowerApi(client: server.client),
    server: srv,
    now: () => now,
  );

  test('처음엔 전체를 받아 저장하고, 최신순 · 날짜로 읽음', () async {
    final s = store();
    expect(await s.count(), 0);

    final r = await s.sync();
    expect(r.full, isTrue);
    expect(r.changed, isTrue);
    expect(r.count, 3);
    expect(server.listQueries.single.containsKey('startDate'), isFalse);

    final rides = await s.rides();
    expect(rides.map((r) => r.id), [3, 2, 1]);
    expect(rides.first.normalizedPower, 165);
    expect((await s.rides(since: DateTime(2026, 11, 15))).map((r) => r.id), [3, 2]);
    expect(await s.lastSyncedAt(), now);
    await s.close();
  });

  test('그 뒤엔 마지막 라이딩 하루 전부터만 받아 덧붙임', () async {
    final s = store();
    await s.sync();
    server.listQueries.clear();

    server.add(4, '2026-11-29T09:00:00', name: '새 라이딩');
    now = now.add(const Duration(hours: 1));
    final r = await s.sync();

    expect(r.full, isFalse);
    expect(r.changed, isTrue);
    expect(server.listQueries.single['startDate'], '2026-11-19');
    expect(server.listQueries.single['endDate'], isNotNull);
    expect((await s.rides()).first.title, '새 라이딩');

    // 바뀐 게 없으면 changed false
    final again = await s.sync();
    expect(again.changed, isFalse);
    expect(again.count, 4);
    await s.close();
  });

  test('서버에서 지운 기록이 있으면(수가 다르면) 전체를 다시 받음', () async {
    final s = store();
    await s.sync();
    server.rides.removeWhere((r) => r['id'] == 1);
    now = now.add(const Duration(hours: 1));

    final r = await s.sync();
    expect(r.full, isTrue);
    expect(r.changed, isTrue);
    expect((await s.rides()).map((r) => r.id), [3, 2]);
    await s.close();
  });

  test('일주일이 지나거나 요청하면 전체를 다시 받아 고친 이름도 반영', () async {
    final s = store();
    await s.sync();
    server.rides.firstWhere((r) => r['id'] == 1)['name'] = '이름 고침';

    now = now.add(const Duration(days: 1));
    expect((await s.sync()).full, isFalse); // 11/1 기록은 증분 범위 밖이라 그대로
    expect((await s.rides()).last.title, isNot('이름 고침'));

    expect((await s.sync(full: true)).full, isTrue);
    expect((await s.rides()).last.title, '이름 고침');

    server.rides.firstWhere((r) => r['id'] == 2)['name'] = '또 고침';
    now = now.add(const Duration(days: 8));
    expect((await s.sync()).full, isTrue);
    expect((await s.rides())[1].title, '또 고침');
    await s.close();
  });

  test('서버마다 따로 저장 (dev 앱과 운영 앱 기록이 섞이지 않음)', () async {
    final dev = store();
    await dev.sync();
    await dev.close();
    final prod = store(srv: 'prod');
    expect(await prod.count(), 0);
    expect(await prod.cachedProfile(), isNull);
    await prod.close();
  });

  test('파워 프로필: 받아서 저장, 오래되면 stale', () async {
    final s = store();
    expect(await s.cachedProfile(), isNull);
    expect(await s.profileStale(), isTrue);

    final p1 = await s.fetchProfile();
    expect(p1.estimatedFtp, 201);
    expect((await s.cachedProfile())!.estimatedFtp, 201);
    expect(await s.profileStale(), isFalse);
    expect(server.profileCalls, 1);

    now = now.add(const Duration(hours: 13));
    expect(await s.profileStale(), isTrue);
    await s.close();
  });

  test('freshRides: 서버와 맞춘 뒤 읽고, 서버가 안 되면 저장된 것으로', () async {
    final s = store();
    server.add(4, '2026-11-30T07:00:00');
    expect((await s.freshRides(since: DateTime(2026, 11, 30))).map((r) => r.id), [4]);

    // 서버가 죽어도 저장된 기록으로
    final down = RideStore(
      dbFactory: databaseFactoryFfi,
      dbPath: p.join(dir.path, 'cache.db'),
      rideApi: RideApi(client: MockClient((_) async => http.Response('down', 503))),
      server: 'dev',
      now: () => now.add(const Duration(hours: 1)),
    );
    await s.close();
    expect((await down.freshRides()).length, 4);
    await down.close();

    // 저장된 것도 없으면 오류 그대로
    final empty = RideStore(
      dbFactory: databaseFactoryFfi,
      dbPath: p.join(dir.path, 'cache.db'),
      rideApi: RideApi(client: MockClient((_) async => http.Response('down', 503))),
      server: 'prod',
    );
    await expectLater(empty.freshRides(), throwsA(isA<ApiException>()));
    await empty.close();
  });

  test('ridesOrSync: 비어 있으면 먼저 받음', () async {
    final s = store();
    final rides = await s.ridesOrSync(since: DateTime(2026, 11, 10));
    expect(rides.map((r) => r.id), [3, 2]);
    await s.close();
  });
}

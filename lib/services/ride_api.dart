import 'package:http/http.dart' as http;

import '../models/ride.dart';
import '../models/ride_detail.dart';
import '../models/ride_pacing.dart';
import 'api_client.dart';

// 백엔드 /api/activity
class RideApi {
  RideApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  // 라이딩 목록, 최신순. size 를 안 주면 서버 기본(최근 5개).
  // 피드는 page · size 로 이어서 받음 (page 0 이 최신)
  Future<List<Ride>> fetchRides({int page = 0, int? size}) async {
    final list =
        await getJson(
              _client,
              '/api/activity/list',
              query: {
                if (size != null) ...{'page': '$page', 'size': '$size'},
              },
            )
            as List;
    final rides = list
        .map((e) => Ride.fromJson(e as Map<String, dynamic>))
        .toList();
    return rides..sort((a, b) => b.startTime.compareTo(a.startTime));
  }

  // [from] 날짜 이후 라이딩 전부 (캐시 없이 쓸 때 훈련 부하 계산용), 최신순
  Future<List<Ride>> fetchRidesSince(DateTime from, {int size = 500}) async {
    final list = await fetchRawRides(from: from, size: size);
    final rides = list.map(Ride.fromJson).toList();
    return rides..sort((a, b) => b.startTime.compareTo(a.startTime));
  }

  // 목록 원본 JSON (캐시에 그대로 저장). 서버는 startDate 를 endDate 와 같이 줄 때만 기간으로 거르므로
  // [from] 을 주면 끝은 내일까지로 붙임. 최신순 page · size
  Future<List<Map<String, dynamic>>> fetchRawRides({
    DateTime? from,
    int page = 0,
    int size = 200,
  }) async {
    final list =
        await getJson(
              _client,
              '/api/activity/list',
              query: {
                if (from != null) ...{
                  'startDate': _date(from),
                  'endDate': _date(DateTime.now().add(const Duration(days: 1))),
                },
                'page': '$page',
                'size': '$size',
              },
              timeout: const Duration(seconds: 30),
            )
            as List;
    return [for (final e in list) e as Map<String, dynamic>];
  }

  // 서버에 있는 라이딩 수 (지운 기록이 있는지 볼 때)
  Future<int> fetchCount() async =>
      (await getJson(_client, '/api/activity/count') as num).toInt();

  static String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<RideDetail> fetchDetail(int id) async => RideDetail.fromJson(
    await getJson(_client, '/api/activity/$id/summary') as Map<String, dynamic>,
  );

  // 페이싱 점검용 거리 구간별 속도 · 파워 · 심박과 FTP (서버가 1초 기록으로 계산해서 조금 걸림)
  Future<RidePacingData> fetchPacing(int id) async => RidePacingData.fromJson(
    await getJson(
          _client,
          '/api/activity/$id/analytics',
          timeout: const Duration(seconds: 30),
        )
        as Map<String, dynamic>,
  );

  // 지나간 구간 기록, 지나간 순서대로
  Future<List<RideSegment>> fetchSegments(int id) async {
    final list = await getJson(_client, '/api/activity/$id/segments') as List;
    return list
        .map((e) => RideSegment.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // AI 분석. 아직 분석하지 않은 라이딩이면 서버가 빈 본문(200)을 주므로 null
  Future<RideAnalysis?> fetchAnalysis(int id) async {
    final Object? body;
    try {
      body = await getJson(_client, '/api/ai/analysis/activity/$id');
    } on ApiException {
      return null;
    } on FormatException {
      return null;
    }
    return body is Map<String, dynamic> ? RideAnalysis.fromJson(body) : null;
  }
}

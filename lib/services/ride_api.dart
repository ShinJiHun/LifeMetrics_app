import 'package:http/http.dart' as http;

import '../models/ride.dart';
import '../models/ride_detail.dart';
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

  // [from] 날짜 이후 라이딩 전부 (훈련 부하 계산용), 최신순
  Future<List<Ride>> fetchRidesSince(DateTime from, {int size = 500}) async {
    final d =
        '${from.year}-${from.month.toString().padLeft(2, '0')}-${from.day.toString().padLeft(2, '0')}';
    final list =
        await getJson(
              _client,
              '/api/activity/list',
              query: {'startDate': d, 'page': '0', 'size': '$size'},
              timeout: const Duration(seconds: 20),
            )
            as List;
    final rides = list
        .map((e) => Ride.fromJson(e as Map<String, dynamic>))
        .toList();
    return rides..sort((a, b) => b.startTime.compareTo(a.startTime));
  }

  Future<RideDetail> fetchDetail(int id) async => RideDetail.fromJson(
    await getJson(_client, '/api/activity/$id/summary') as Map<String, dynamic>,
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

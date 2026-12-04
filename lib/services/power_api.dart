import 'package:http/http.dart' as http;

import '../models/power_profile.dart';
import '../models/ride_trend.dart';
import '../models/training_goal.dart';
import 'api_client.dart';

// 백엔드 /api/power
class PowerApi {
  PowerApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  // 서버가 라이딩마다 파워 기록을 처음 계산할 땐 몇 초 걸려서 넉넉히 기다림
  Future<PowerProfile> fetchProfile() async =>
      PowerProfile.fromJson(await fetchProfileJson());

  // 웹에서 설정한 진행 중인 FTP 훈련 목표 (/api/ride/goal 의 goal). 없으면 null
  Future<TrainingGoal?> fetchTrainingGoal() async {
    final body = await getJson(_client, '/api/ride/goal', timeout: const Duration(seconds: 30));
    return body is Map<String, dynamic> ? TrainingGoal.fromView(body) : null;
  }

  // 동계 훈련 추이: 라이딩마다 EF · 심박 드리프트 · 케이던스 (처음엔 서버가 라이딩별로 계산해 느림)
  Future<RideTrend> fetchTrend({int days = 365}) async => RideTrend.fromJson(
    await getJson(_client, '/api/ride/trend', query: {'days': '$days'}, timeout: const Duration(seconds: 60))
        as Map<String, dynamic>,
  );

  // 원본 JSON (폰 캐시에 그대로 저장)
  Future<Map<String, dynamic>> fetchProfileJson() async =>
      await getJson(
            _client,
            '/api/power/profile',
            timeout: const Duration(seconds: 40),
          )
          as Map<String, dynamic>;
}

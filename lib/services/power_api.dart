import 'package:http/http.dart' as http;

import '../models/power_profile.dart';
import 'api_client.dart';

// 백엔드 /api/power
class PowerApi {
  PowerApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  // 서버가 라이딩마다 파워 기록을 처음 계산할 땐 몇 초 걸려서 넉넉히 기다림
  Future<PowerProfile> fetchProfile() async =>
      PowerProfile.fromJson(await fetchProfileJson());

  // 원본 JSON (폰 캐시에 그대로 저장)
  Future<Map<String, dynamic>> fetchProfileJson() async =>
      await getJson(
            _client,
            '/api/power/profile',
            timeout: const Duration(seconds: 40),
          )
          as Map<String, dynamic>;
}

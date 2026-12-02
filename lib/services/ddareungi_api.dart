import 'package:http/http.dart' as http;

import '../models/ddareungi_strava.dart';
import 'api_client.dart';

// 백엔드 /api/ddareungi. Strava 가져오기는 서버가 자기 Strava 키로 받아 저장 (POST 라 관리자 전용)
class DdareungiApi {
  DdareungiApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<bool> loginAdmin(String password) => postAdminLogin(_client, password);

  // 최근 [days]일 Strava 활동 중 장비가 따릉이인 것. dryRun 이면 저장하지 않고 목록만.
  // 서버가 Strava 를 여러 번 부르고 경로까지 받아서 오래 걸릴 수 있음
  Future<DdareungiStravaResult> importFromStrava({
    required int days,
    required bool dryRun,
  }) async {
    final body = await sendAdminJson(
      _client,
      'POST',
      '/api/ddareungi/strava/import?days=$days&dryRun=$dryRun',
      timeout: const Duration(seconds: 120),
    );
    if (body is! Map<String, dynamic>) {
      throw const ApiException('Strava 가져오기 응답을 읽지 못했어요');
    }
    return DdareungiStravaResult.fromJson(body);
  }
}

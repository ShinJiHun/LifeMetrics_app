import 'package:http/http.dart' as http;

import 'api_client.dart';

// 대화 한 마디
class CoachMessage {
  const CoachMessage({required this.fromUser, required this.text, this.tools = const []});

  final bool fromUser;
  final String text;
  final List<String> tools; // 코치가 답을 만들며 조회한 도구 이름 (답변에만)

  Map<String, String> toJson() => {
    'role': fromUser ? 'user' : 'assistant',
    'content': text,
  };
}

class CoachReply {
  const CoachReply({required this.message, this.sessionId});

  final CoachMessage message;
  final int? sessionId;
}

// 백엔드 /api/athlete/chat: 애슐리트 페르소나 코치. 관리자 전용 → 로그인 전이면 AdminRequiredException
class AthleteCoachApi {
  AthleteCoachApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<bool> loginAdmin(String password) => postAdminLogin(_client, password);

  // 지금까지의 대화 전체를 보내고 답을 받음. 코치가 기록을 여러 번 조회해서 오래 걸릴 수 있음
  Future<CoachReply> ask(List<CoachMessage> history, {int? sessionId}) async {
    final body = await sendAdminJson(
      _client,
      'POST',
      '/api/athlete/chat',
      body: {
        'sessionId': ?sessionId,
        'messages': [for (final m in history) m.toJson()],
      },
      timeout: const Duration(seconds: 150),
    );
    if (body is! Map) throw const ApiException('코치 답을 읽지 못했어요');
    final reply = (body['reply'] as String?)?.trim() ?? '';
    if (reply.isEmpty) throw const ApiException('코치가 답을 주지 않았어요');
    return CoachReply(
      message: CoachMessage(
        fromUser: false,
        text: reply,
        tools: [
          for (final t in body['toolCalls'] as List? ?? const [])
            if (t is Map && t['name'] is String) t['name'] as String,
        ],
      ),
      sessionId: (body['sessionId'] as num?)?.toInt() ?? sessionId,
    );
  }
}

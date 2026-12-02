import 'package:flutter/material.dart';

import '../../../models/athlete_section.dart';
import '../../../models/coach_prompt.dart';
import '../../../models/rando_goal.dart';
import '../../../models/training_goal.dart';
import '../../../services/api_client.dart';
import '../../../services/athlete_coach_api.dart';
import '../../../widgets/admin_login_dialog.dart';

// 랜도너 목표 > 동계 코칭: 목표 거리 · 대회 시기 · 앱이 계산한 비교 결과를 애슐리트 코치에게 넘기고,
// 코치가 라이딩 · 체성분 · 식단 · 웨이트 · 치료 기록을 직접 조회해 답함. 이어서 질문할 수 있음
class WinterCoachScreen extends StatefulWidget {
  const WinterCoachScreen({
    super.key,
    required this.goal,
    required this.restHours,
    required this.checks,
    required this.today,
    this.api,
    this.initialEvent,
    this.trainingGoal,
    this.onEventChanged,
  });

  final RandoGoal goal;
  final double restHours;
  final List<TargetCheck> checks;
  final DateTime today;
  final AthleteCoachApi? api;
  final DateTime? initialEvent; // 저장해 둔 대회 시기 (없으면 다음 3월)
  final TrainingGoal? trainingGoal; // 웹의 FTP 훈련 목표, 있으면 질문에 같이
  final ValueChanged<DateTime>? onEventChanged;

  @override
  State<WinterCoachScreen> createState() => _WinterCoachScreenState();
}

const _toolLabels = {
  'get_activities': '라이딩',
  'get_activity_detail': '라이딩 상세',
  'get_ride_stats': '라이딩 통계',
  'get_power_profile': '파워 프로필',
  'get_body_records': '체성분',
  'get_daily_summaries': '식단 · 하루 요약',
  'get_fitness_sessions': '웨이트',
  'get_health_checkups': '건강검진',
  'get_treatments': '치료 기록',
  'get_profile_and_gear': '프로필 · 장비',
  'get_randonneuring_record': '랜도너스 기록',
  'get_segment_history': '구간 기록',
  'search_notes': '메모',
};

class _WinterCoachScreenState extends State<WinterCoachScreen> {
  static final _color = AthleteSection.riding.color;

  late final AthleteCoachApi _api = widget.api ?? AthleteCoachApi();
  // 저장해 둔 대회 시기가 고를 수 있는 범위(다음 달 ~ 12개월 뒤)에 있으면 그걸로, 아니면 다음 3월
  late DateTime _event = () {
    final e = widget.initialEvent;
    final t = widget.today;
    final first = DateTime(t.year, t.month + 1), last = DateTime(t.year, t.month + 12);
    return e != null && !e.isBefore(first) && !e.isAfter(last) ? e : nextMarch(t);
  }();
  final Set<CoachFocus> _focus = {...CoachFocus.values};
  final List<CoachMessage> _messages = [];
  final _input = TextEditingController();
  final _scroll = ScrollController();
  int? _sessionId;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get _prompt => winterCoachPrompt(
    goal: widget.goal,
    restHours: widget.restHours,
    checks: widget.checks,
    event: _event,
    focus: _focus,
    today: widget.today,
    trainingGoal: widget.trainingGoal,
  );

  // 질문 하나를 붙여 보내고 답을 받음. 로그인이 필요하면 한 번 로그인 후 다시
  Future<void> _send(String text) async {
    final question = text.trim();
    if (question.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _messages.add(CoachMessage(fromUser: true, text: question));
    });
    _scrollToEnd();
    try {
      CoachReply reply;
      try {
        reply = await _api.ask(_messages, sessionId: _sessionId);
      } on AdminRequiredException {
        if (!mounted || !await loginAdminWithDialog(context, _api.loginAdmin)) {
          throw const ApiException('관리자 로그인이 필요해요');
        }
        reply = await _api.ask(_messages, sessionId: _sessionId);
      }
      if (!mounted) return;
      setState(() {
        _messages.add(reply.message);
        _sessionId = reply.sessionId;
      });
      _input.clear();
      _scrollToEnd();
    } on ApiException catch (e) {
      if (!mounted) return;
      // 보낸 질문을 되돌려서 다시 보낼 수 있게
      setState(() => _messages.removeLast());
      if (_messages.isNotEmpty) _input.text = question;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _scrollToEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final started = _messages.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('동계 코칭'),
      ),
      body: Column(
        children: [
          Expanded(child: started ? _conversation() : _setup()),
          if (_busy)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                children: [
                  LinearProgressIndicator(minHeight: 2, color: _color),
                  const SizedBox(height: 6),
                  Text(
                    '코치가 기록을 살펴보는 중이에요 (1~2분 걸릴 수 있어요)',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                  ),
                ],
              ),
            ),
          if (started) _inputBar(),
        ],
      ),
    );
  }

  Widget _setup() {
    final muted = Colors.white.withValues(alpha: 0.55);
    final g = widget.goal;
    final months = [
      for (var i = 1; i <= 12; i++) DateTime(widget.today.year, widget.today.month + i),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          '${g.distanceKm}km 브레베 (제한 ${g.limitLabel})',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          '목표 비교 결과와 함께 코치에게 물어봐요. 코치는 라이딩 · 체성분 · 삼성헬스 식단 요약 · 웨이트 · 치료 기록을 직접 조회해서 답해요.',
          style: TextStyle(color: muted, fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 20),
        Text('대회 시기', style: TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 6),
        DropdownButtonFormField<DateTime>(
          initialValue: months.contains(_event) ? _event : months.first,
          dropdownColor: const Color(0xFF2A2645),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.05),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
          items: [
            for (final m in months)
              DropdownMenuItem(value: m, child: Text('${m.year}년 ${m.month}월')),
          ],
          onChanged: (m) {
            if (m == null) return;
            setState(() => _event = m);
            widget.onEventChanged?.call(m);
          },
        ),
        const SizedBox(height: 20),
        Text('같이 봐 줄 것', style: TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 6),
        for (final f in CoachFocus.values)
          CheckboxListTile(
            value: _focus.contains(f),
            contentPadding: EdgeInsets.zero,
            activeColor: _color,
            title: Text(f.label),
            subtitle: Text(f.detail, style: TextStyle(color: muted, fontSize: 12)),
            onChanged: (on) => setState(() => on == true ? _focus.add(f) : _focus.remove(f)),
          ),
        Text(
          '동계 단계별 계획은 항상 같이 받아요.',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('코치에게 보낼 질문 보기', style: TextStyle(color: muted, fontSize: 13)),
            children: [
              SelectableText(
                _prompt,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12, height: 1.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : () => _send(_prompt),
          style: FilledButton.styleFrom(
            backgroundColor: _color,
            minimumSize: const Size.fromHeight(48),
          ),
          icon: const Icon(Icons.auto_awesome),
          label: const Text('코칭 받기'),
        ),
        const SizedBox(height: 12),
        Text(
          '코치의 조언은 기록을 바탕으로 한 참고 의견이에요. 통증 · 치료 · 약은 진료받는 의사와 먼저 상의하세요.',
          style: TextStyle(color: muted, fontSize: 11, height: 1.4),
        ),
      ],
    );
  }

  Widget _conversation() {
    final muted = Colors.white.withValues(alpha: 0.55);
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      itemCount: _messages.length,
      itemBuilder: (context, i) {
        final m = _messages[i];
        if (m.fromUser) {
          // 첫 질문은 길어서 요약만
          final text = i == 0
              ? '동계 코칭 요청 · ${widget.goal.distanceKm}km · ${_event.year}년 ${_event.month}월'
              : m.text;
          return Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(top: 8, bottom: 8, left: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: _color.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(text, style: const TextStyle(fontSize: 14)),
            ),
          );
        }
        final tools = {
          for (final t in m.tools) _toolLabels[t] ?? t,
        };
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(m.text, style: const TextStyle(fontSize: 14, height: 1.55)),
              if (tools.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('조회한 기록: ${tools.join(' · ')}', style: TextStyle(color: muted, fontSize: 11)),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _inputBar() => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _input,
              enabled: !_busy,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: _send,
              decoration: InputDecoration(
                hintText: '이어서 물어보기 (예: 로라방 주 2회면 어떻게 나눌까?)',
                isDense: true,
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.06),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: _busy ? null : () => _send(_input.text),
            icon: Icon(Icons.send, color: _color),
          ),
        ],
      ),
    ),
  );
}

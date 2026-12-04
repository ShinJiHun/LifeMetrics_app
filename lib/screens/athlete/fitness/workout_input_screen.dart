import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/athlete_section.dart';
import '../../../models/today_plan.dart';
import '../../../models/workout.dart';
import '../../../services/api_client.dart';
import '../../../services/cut_planner.dart';
import '../../../services/fitness_api.dart';
import '../../../utils/format.dart';
import '../../../widgets/bottom_action_bar.dart';
import '../../../widgets/admin_login_dialog.dart';
import 'cardio_actual_card.dart';
import 'exercise_picker_sheet.dart';
import 'workout_done_dialog.dart';
import 'workout_recommend_screen.dart' show ExerciseGif;

// 피트니스 입력: 날짜 · PT 여부 → 운동 종목 고르기 → 세트별 무게 × 횟수 → 저장.
// 유산소 종목(카테고리 '유산소')은 세트 대신 시간 · 칼로리 · 거리 · 심박 + 기구 설정(경사 · 속도 ...)을 받음.
// [plan] 이 있으면 '오늘 추천 운동 입력': 저장한 추천으로 채우고 고른 유산소 입력칸을 함께 보여줌
class WorkoutInputScreen extends StatefulWidget {
  const WorkoutInputScreen({
    super.key,
    this.api,
    this.now,
    this.initial,
    this.plan,
  });

  final FitnessApi? api;
  final DateTime? now; // 테스트에서 '오늘' 고정용
  // 미리 채워 둘 운동과 세트 (추천 화면의 '이대로 입력하기')
  final List<(ExerciseItem, List<WorkoutSet>)>? initial;
  final TodayPlan? plan; // 저장한 오늘 추천

  @override
  State<WorkoutInputScreen> createState() => _WorkoutInputScreenState();
}

class _WorkoutInputScreenState extends State<WorkoutInputScreen> {
  static final _color = AthleteSection.fitness.color;

  late final FitnessApi _api = widget.api ?? FitnessApi();
  late final DateTime _today = _dayOf(widget.now ?? DateTime.now());
  late DateTime _date = _today;
  bool _isPT = false;
  late final _drafts = <_DraftExercise>[
    for (final (item, sets)
        in widget.initial ?? const <(ExerciseItem, List<WorkoutSet>)>[])
      _DraftExercise(item, sets: sets),
    for (final r in widget.plan?.exercises ?? const [])
      _DraftExercise(
        r.item,
        sets: [
          for (var s = 1; s <= r.sets; s++)
            WorkoutSet(setNumber: s, weight: r.weight, reps: r.targetReps),
        ],
      ),
  ];
  late TodayPlan? _plan = widget.plan;
  // 고른 유산소 입력칸 (적는 대로 폰에 저장해 앱을 닫아도 남음)
  late final Map<String, TextEditingController> _cardioFields = {
    if (_plan?.cardio case final c?)
      for (final key in cardioFieldKeys(c))
        key: TextEditingController(text: c.actual[key] ?? ''),
  };
  bool _saving = false;

  bool get _isEmpty => _drafts.isEmpty && _plan?.cardio == null;

  // 종목 목록은 처음 고를 때 한 번만 받아 둠
  Future<(List<ExerciseCategory>, List<ExerciseItem>)>? _catalog;

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  @override
  void dispose() {
    for (final d in _drafts) {
      d.dispose();
    }
    for (final c in _cardioFields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _saveCardioDraft() {
    final plan = _plan;
    final cardio = plan?.cardio;
    if (plan == null || cardio == null) return;
    _plan = plan.copyWith(
      cardio: cardio.withActual({
        for (final MapEntry(:key, :value) in _cardioFields.entries)
          if (value.text.trim().isNotEmpty) key: value.text.trim(),
      }),
    );
    TodayPlanStore.save(_plan!).ignore();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: _today,
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _addExercise() async {
    final catalog = _catalog ??= () async {
      try {
        return (await _api.fetchCategories(), await _api.fetchItems());
      } catch (_) {
        _catalog = null; // 다음에 열 때 다시 받게
        rethrow;
      }
    }();
    final item = await showExercisePicker(context, catalog: catalog);
    if (item == null || !mounted) return;
    final (categories, _) = await catalog;
    if (!mounted) return;
    setState(
      () => _drafts.add(
        _DraftExercise(item, isCardio: _isCardioItem(item, categories)),
      ),
    );
  }

  // 서버 카테고리 이름이 '유산소'(백엔드 ExerciseLogService.CARDIO_CATEGORY)이거나
  // 이름으로 아는 유산소 기구(러닝머신 · 사이클 ...)면 유산소로 입력
  static bool _isCardioItem(ExerciseItem item, List<ExerciseCategory> cats) =>
      cats.any((c) => c.id == item.categoryId && c.name == '유산소') ||
      CardioMachine.forItemName(item.nameKo) != null;

  // 유산소 종목 기록. 시간을 안 적은 게 하나라도 있으면 null
  List<CardioLog>? _validCardio() {
    final logs = <CardioLog>[];
    for (final d in _drafts.where((d) => d.isCardio)) {
      final log = d.toCardioLog();
      if (log == null) return null;
      logs.add(log);
    }
    return logs;
  }

  // 모든 세트에 횟수가 있어야 저장. 무게를 비우면 맨몸으로 보고 0kg
  List<WorkoutExercise>? _validExercises() {
    final exercises = <WorkoutExercise>[];
    for (final d in _drafts.where((d) => !d.isCardio)) {
      final sets = <WorkoutSet>[];
      for (final (i, s) in d.sets.indexed) {
        final reps = int.tryParse(s.reps.text);
        if (reps == null || reps <= 0) return null;
        sets.add(
          WorkoutSet(
            setNumber: i + 1,
            weight: double.tryParse(s.weight.text) ?? 0,
            reps: reps,
          ),
        );
      }
      if (sets.isEmpty) return null;
      exercises.add(WorkoutExercise(exerciseItemId: d.item.id, sets: sets));
    }
    return exercises;
  }

  // 완료 화면에 보여줄 운동: 웨이트는 세트 요약, 유산소는 시간 · 칼로리
  List<DoneEntry> _doneEntries(List<WorkoutExercise> exercises, List<CardioLog> cardio) {
    final items = {for (final d in _drafts) d.item.id: d.item};
    return [
      for (final e in exercises)
        DoneEntry(
          name: items[e.exerciseItemId]?.nameKo ?? '운동',
          gifUrl: items[e.exerciseItemId]?.gifUrl,
          summary: setSummary(e.sets),
          volumeKg: e.sets.fold<double>(0, (v, s) => v + (s.weight ?? 0) * (s.reps ?? 0)),
        ),
      for (final c in cardio)
        DoneEntry(
          name: c.name,
          gifUrl: items[c.exerciseItemId]?.gifUrl,
          summary: [
            '${formatNum(c.minutes)}분',
            if (c.kcal != null) '${c.kcal}kcal',
            if (c.distanceKm != null) '${formatNum(c.distanceKm!)}km',
          ].join(' · '),
        ),
    ];
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final exercises = _validExercises();
    if (exercises == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('모든 세트에 횟수를 입력해 주세요')),
      );
      return;
    }
    final draftCardio = _validCardio();
    if (draftCardio == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('유산소는 시간(분)을 입력해 주세요')),
      );
      return;
    }

    // 유산소: 시간을 적어야 기록. 비어 있으면 빼고 저장할지 물음
    final cardio = _plan?.cardio;
    final cardioLog = cardio?.toLog();
    if (cardio != null && cardioLog == null) {
      final noItem = cardio.itemId == null;
      if (exercises.isEmpty && draftCardio.isEmpty) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              noItem ? '서버에 이 유산소 종목이 없어 저장할 수 없어요' : '유산소 실제 시간(분)을 입력해 주세요',
            ),
          ),
        );
        return;
      }
      final skip = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(noItem ? '유산소는 저장할 수 없어요' : '유산소 시간이 비어 있어요'),
          content: const Text('추천 유산소는 빼고 나머지만 저장할까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('돌아가기'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('빼고 저장'),
            ),
          ],
        ),
      );
      if (skip != true || !mounted) return;
    }

    Future<void> log() => _api.logWorkout(
      date: _date,
      isPT: _isPT,
      exercises: exercises,
      cardio: [?cardioLog, ...draftCardio],
    );

    setState(() => _saving = true);
    try {
      try {
        await log();
      } on AdminRequiredException {
        // 저장은 관리자만 가능. 비밀번호로 로그인한 뒤 한 번 더 보냄
        if (!mounted || !await loginAdminWithDialog(context, _api.loginAdmin)) {
          return;
        }
        await log();
      }
      messenger.showSnackBar(const SnackBar(content: Text('운동을 저장했어요')));
      if (mounted) {
        // 저장 버튼의 진행 표시를 먼저 끄고 완료 화면을 띄움
        setState(() => _saving = false);
        await showWorkoutDone(context, color: _color, entries: _doneEntries(exercises, [?cardioLog, ...draftCardio]));
      }
      if (_plan case final plan?) {
        // 오늘 추천은 기록 완료로 표시하고 화면을 닫음
        await TodayPlanStore.save(plan.copyWith(logged: true));
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      if (!mounted) return;
      setState(() {
        for (final d in _drafts) {
          d.dispose();
        }
        _drafts.clear();
      });
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text(_plan == null ? '운동 입력' : '오늘 추천 운동 입력'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Material(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.event, color: _color),
                  title: const Text('날짜'),
                  trailing: Text(
                    _date == _today
                        ? '오늘 (${formatDate(_date)})'
                        : formatDate(_date),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: _pickDate,
                ),
                SwitchListTile(
                  secondary: Icon(Icons.person, color: _color),
                  title: const Text('PT 수업'),
                  value: _isPT,
                  activeThumbColor: _color,
                  onChanged: (v) => setState(() => _isPT = v),
                ),
              ],
            ),
          ),
          if (_plan?.logged ?? false)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.green.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text('오늘 추천 운동은 이미 기록했어요. 다시 저장하면 한 번 더 기록돼요'),
            ),
          if (_plan?.cardio case final cardio?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: CardioActualCard(
                cardio: cardio,
                fields: _cardioFields,
                color: _color,
                enabled: true,
                onChanged: _saveCardioDraft,
              ),
            ),
          for (final (i, d) in _drafts.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _DraftCard(
                key: ObjectKey(d),
                draft: d,
                color: _color,
                onChanged: () => setState(() {}),
                onRemove: () => setState(() => _drafts.removeAt(i).dispose()),
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _addExercise,
            style: OutlinedButton.styleFrom(
              foregroundColor: _color,
              side: BorderSide(color: _color.withValues(alpha: 0.6)),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.add),
            label: const Text('운동 추가'),
          ),
        ],
      ),
      bottomNavigationBar: BottomActionBar(
        child: FilledButton(
          onPressed: _isEmpty || _saving ? null : _save,
          style: FilledButton.styleFrom(
            backgroundColor: _color,
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
          child: _saving
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _isEmpty ? '운동을 추가해 주세요' : '저장',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ),
    );
  }
}

// 입력 중인 세트 하나. 무게/횟수 입력칸
class _DraftSet {
  _DraftSet({String weight = '', String reps = ''})
    : weight = TextEditingController(text: weight),
      reps = TextEditingController(text: reps);

  final TextEditingController weight;
  final TextEditingController reps;

  void dispose() {
    weight.dispose();
    reps.dispose();
  }
}

class _DraftExercise {
  _DraftExercise(
    this.item, {
    List<WorkoutSet> sets = const [],
    this.isCardio = false,
  }) : machine = isCardio ? CardioMachine.forItemName(item.nameKo) : null,
       sets = sets.isEmpty
          ? [_DraftSet()]
          : [
              for (final s in sets)
                _DraftSet(
                  weight: s.weight == null || s.weight == 0
                      ? ''
                      : formatNum(s.weight!),
                  reps: s.reps?.toString() ?? '',
                ),
            ];

  final ExerciseItem item;
  final List<_DraftSet> sets;
  final bool isCardio;
  final CardioMachine? machine; // 기구를 알면 경사 · 속도 같은 설정칸을 더 보여줌

  // 유산소 입력칸: (키, 이름, 단위, 소수점, 콜론)
  late final List<(String, String, String, bool, bool)> cardioSpecs = [
    ('minutes', '시간', '분', true, false),
    ('kcal', '기기 칼로리', 'kcal', false, false),
    for (final (key, label, unit)
        in machine?.extras ?? const <(String, String, String)>[])
      (key, label, unit, key != 'pace', key == 'pace'),
    ('distance', '거리', 'km', true, false),
    ('avgHr', '평균 심박', 'bpm', false, false),
  ];
  late final Map<String, TextEditingController> cardio = {
    for (final (key, _, _, _, _) in cardioSpecs) key: TextEditingController(),
  };

  String _v(String key) => cardio[key]?.text.trim() ?? '';

  // 시간을 적었으면 기록으로. 기구 설정은 서버에 칸이 없어 메모로 ('경사 12% · 속도 5.5km/h')
  CardioLog? toCardioLog() {
    final minutes = double.tryParse(_v('minutes'));
    if (minutes == null || minutes <= 0) return null;
    final settings = [
      for (final (key, label, unit)
          in machine?.extras ?? const <(String, String, String)>[])
        if (_v(key).isNotEmpty) '$label ${_v(key)}$unit',
    ];
    return CardioLog(
      exerciseItemId: item.id,
      name: item.nameKo,
      minutes: minutes,
      distanceKm: double.tryParse(_v('distance')),
      kcal: int.tryParse(_v('kcal')),
      avgHr: int.tryParse(_v('avgHr')),
      memo: settings.isEmpty ? null : settings.join(' · '),
    );
  }

  // 카드 머리 요약: '3세트 · 총 30회 · 볼륨 600kg' (횟수를 하나도 안 적었으면 null)
  String? get summary {
    var reps = 0;
    double volume = 0;
    for (final s in sets) {
      final r = int.tryParse(s.reps.text) ?? 0;
      reps += r;
      volume += r * (double.tryParse(s.weight.text) ?? 0);
    }
    if (reps == 0) return null;
    return [
      '${sets.length}세트',
      '총 $reps회',
      if (volume > 0) '볼륨 ${formatNum(volume)}kg',
    ].join(' · ');
  }

  // 새 세트는 직전 세트 값으로 채워 둠
  void addSet() => sets.add(
    _DraftSet(
      weight: sets.lastOrNull?.weight.text ?? '',
      reps: sets.lastOrNull?.reps.text ?? '',
    ),
  );

  void dispose() {
    for (final s in sets) {
      s.dispose();
    }
    if (isCardio) {
      for (final c in cardio.values) {
        c.dispose();
      }
    }
  }
}

class _DraftCard extends StatelessWidget {
  const _DraftCard({
    super.key,
    required this.draft,
    required this.color,
    required this.onChanged,
    required this.onRemove,
  });

  final _DraftExercise draft;
  final Color color;
  final VoidCallback onChanged; // 세트 추가/삭제 후 다시 그리기
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final item = draft.item;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (item.hasGif) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox.square(
                    dimension: 64,
                    child: ExerciseGif(url: item.gifUrl, cacheWidth: 192),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.nameKo,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (item.equipmentLabel != null)
                      Text(
                        item.equipmentLabel!,
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    if (!draft.isCardio && draft.summary != null)
                      Text(
                        draft.summary!,
                        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '운동 빼기',
                onPressed: onRemove,
                icon: Icon(Icons.close, color: muted),
              ),
            ],
          ),
          if (draft.isCardio)
            _CardioFields(draft: draft)
          else ...[
          for (final (i, s) in draft.sets.indexed)
            _SetCard(
              index: i,
              set: s,
              color: color,
              onRemove: draft.sets.length > 1
                  ? () {
                      draft.sets.removeAt(i).dispose();
                      onChanged();
                    }
                  : null,
              onChanged: onChanged,
            ),
          TextButton.icon(
            onPressed: () {
              draft.addSet();
              onChanged();
            },
            style: TextButton.styleFrom(foregroundColor: color),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('세트 추가'),
          ),
          ],
        ],
      ),
    );
  }
}

// 세트 하나 = 카드 하나 (삼성헬스 운동 기록 화면처럼): 세트 번호 · 빼기, 반복 횟수, 무게
class _SetCard extends StatelessWidget {
  const _SetCard({
    required this.index,
    required this.set,
    required this.color,
    required this.onChanged,
    this.onRemove,
  });

  final int index;
  final _DraftSet set;
  final Color color;
  final VoidCallback onChanged;
  final VoidCallback? onRemove; // 세트가 하나뿐이면 null

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    return Container(
      margin: const EdgeInsets.only(top: 10, right: 8),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '세트${index + 1}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              if (onRemove != null)
                IconButton(
                  tooltip: '세트 빼기',
                  visualDensity: VisualDensity.compact,
                  onPressed: onRemove,
                  icon: Icon(Icons.close, color: muted, size: 20),
                )
              else
                const SizedBox(height: 40),
            ],
          ),
          _StepRow(label: '반복 횟수', controller: set.reps, suffix: '회', step: 1, onChanged: onChanged),
          const SizedBox(height: 8),
          _StepRow(
            label: '무게',
            controller: set.weight,
            suffix: 'kg',
            step: 2.5,
            decimal: true,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

// 이름 | [-] 입력칸 [+]
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.label,
    required this.controller,
    required this.suffix,
    required this.step,
    required this.onChanged,
    this.decimal = false,
  });

  final String label;
  final TextEditingController controller;
  final String suffix;
  final double step;
  final bool decimal;
  final VoidCallback onChanged;

  void _bump(double by) {
    final v = (double.tryParse(controller.text) ?? 0) + by;
    final next = v <= 0 ? 0.0 : v;
    controller.text = next == 0 ? '' : formatNum(next);
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(label, style: TextStyle(color: muted, fontSize: 14)),
        ),
        IconButton(
          tooltip: '$label 줄이기',
          visualDensity: VisualDensity.compact,
          onPressed: () => _bump(-step),
          icon: Icon(Icons.remove, color: muted),
        ),
        Expanded(
          child: _NumberField(
            controller: controller,
            suffix: suffix,
            decimal: decimal,
            onChanged: (_) => onChanged(),
          ),
        ),
        IconButton(
          tooltip: '$label 늘리기',
          visualDensity: VisualDensity.compact,
          onPressed: () => _bump(step),
          icon: Icon(Icons.add, color: muted),
        ),
      ],
    );
  }
}

// 유산소 입력칸: 두 칸씩 한 줄
class _CardioFields extends StatelessWidget {
  const _CardioFields({required this.draft});

  final _DraftExercise draft;

  @override
  Widget build(BuildContext context) {
    final fields = [
      for (final (key, label, unit, decimal, colon) in draft.cardioSpecs)
        _NumberField(
          controller: draft.cardio[key]!,
          suffix: unit,
          label: label,
          decimal: decimal,
          colon: colon,
        ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 12, right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < fields.length; i += 2)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(child: fields[i]),
                  const SizedBox(width: 10),
                  Expanded(
                    child: i + 1 < fields.length
                        ? fields[i + 1]
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          Text(
            '시간은 꼭 적어 주세요. 나머지는 기기에 나온 값만',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.suffix,
    this.label,
    this.decimal = false,
    this.colon = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final String suffix;
  final String? label;
  final ValueChanged<String>? onChanged;
  final bool decimal; // 무게는 소수점 허용 (2.5kg 원판 등)
  final bool colon; // 로잉 500m 페이스 2:05

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      inputFormatters: [
        FilteringTextInputFormatter.allow(
          colon
              ? RegExp(r'[\d:]')
              : decimal
              ? RegExp(r'^\d*\.?\d{0,2}')
              : RegExp(r'\d'),
        ),
      ],
      textAlign: TextAlign.end,
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
        suffixText: suffix,
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.06),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

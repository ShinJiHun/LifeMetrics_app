import 'package:flutter/material.dart';

import '../../../models/workout.dart';
import '../../../utils/format.dart';
import 'workout_recommend_screen.dart' show ExerciseGif;

// 운동 저장 뒤 '운동 완료' 화면: 종목마다 GIF · 완료 체크 · 세트 요약, 맨 아래 총 볼륨
class DoneEntry {
  const DoneEntry({required this.name, required this.summary, this.gifUrl, this.volumeKg = 0});

  final String name;
  final String summary; // '3세트 · 15 · 15 · 12회 · 최고 20kg' / '30분 · 250kcal'
  final String? gifUrl;
  final double volumeKg;
}

// 세트 요약: 횟수를 나열하고, 무게가 있으면 최고 무게
String setSummary(List<WorkoutSet> sets) {
  final reps = sets.map((s) => '${s.reps ?? 0}').join(' · ');
  final top = sets.fold<double>(0, (m, s) => (s.weight ?? 0) > m ? s.weight! : m);
  return [
    '${sets.length}세트',
    '$reps회',
    top > 0 ? '최고 ${formatNum(top)}kg' : '맨몸',
  ].join(' · ');
}

Future<void> showWorkoutDone(
  BuildContext context, {
  required Color color,
  required List<DoneEntry> entries,
}) {
  if (entries.isEmpty) return Future.value();
  return showDialog<void>(
    context: context,
    builder: (context) => WorkoutDoneDialog(color: color, entries: entries),
  );
}

class WorkoutDoneDialog extends StatelessWidget {
  const WorkoutDoneDialog({super.key, required this.color, required this.entries});

  final Color color;
  final List<DoneEntry> entries;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    final volume = entries.fold<double>(0, (v, e) => v + e.volumeKg);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle, color: color, size: 52),
              const SizedBox(height: 8),
              const Text('운동 완료', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                [
                  '${entries.length}종목',
                  if (volume > 0) '총 볼륨 ${formatThousands(volume)}kg',
                ].join(' · '),
                style: TextStyle(color: muted, fontSize: 13),
              ),
              const SizedBox(height: 14),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) => _DoneRow(entry: entries[i], color: color),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: color,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('확인', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DoneRow extends StatelessWidget {
  const _DoneRow({required this.entry, required this.color});

  final DoneEntry entry;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox.square(
              dimension: 88,
              child: ExerciseGif(url: entry.gifUrl, cacheWidth: 264),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.check, color: color, size: 18),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        entry.name,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  entry.summary,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

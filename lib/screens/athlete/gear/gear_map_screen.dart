import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/gear_map.dart';
import '../../../utils/format.dart';

// 내 자전거 > 기어 지도: 체인링 · 카세트 위치, 상황 구간, 속도별 케이던스, 실제 평지 기어 습관
class GearMapScreen extends StatefulWidget {
  const GearMapScreen({
    super.key,
    required this.title,
    required this.map,
    required this.color,
    this.bikeId,
  });

  final String title;
  final int? bikeId; // 평지 체인링 선택을 자전거마다 저장
  final GearMap map;
  final Color color;

  @override
  State<GearMapScreen> createState() => _GearMapScreenState();
}

class _GearMapScreenState extends State<GearMapScreen> {
  static const _presets = <(String, double)>[
    ('급경사', 10),
    ('오르막', 16),
    ('순항', 22),
    ('빠른 평지', 26),
    ('뒷바람', 33),
    ('내리막', 36),
  ];

  late int _front;
  late int _rear;
  late int _flatFront; // 평지에서 주로 쓸 체인링
  double _kmh = 22;

  GearMap get _m => widget.map;

  String get _prefKey => 'gear_map_flat_front_${widget.bikeId ?? widget.title}';

  @override
  void initState() {
    super.initState();
    _flatFront = _m.flatFront;
    _pick(_kmh);
    _loadPref();
  }

  Future<void> _loadPref() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getInt(_prefKey);
      if (saved != null && _m.fronts.contains(saved) && saved != _flatFront && mounted) {
        setState(() {
          _flatFront = saved;
          _pick(_kmh);
        });
      }
    } catch (_) {}
  }

  void _setFlatFront(int f) {
    setState(() {
      _flatFront = f;
      _pick(_kmh);
    });
    SharedPreferences.getInstance().then((p) => p.setInt(_prefKey, f), onError: (Object _) => false);
  }

  void _pick(double kmh) {
    final (f, r) = _m.bestFor(kmh, prefer: _flatFront);
    _kmh = kmh;
    _front = f;
    _rear = r;
  }

  void _preset(double kmh) => setState(() => _pick(kmh));

  @override
  Widget build(BuildContext context) {
    final m = _m;
    final muted = Colors.white.withValues(alpha: 0.55);
    final rpm = m.rpm(_front, _rear, _kmh).round();
    final zone = m.zone(_front, _rear);
    final rpmColor = rpm < 70
        ? const Color(0xFFF87171)
        : rpm >= 80 && rpm <= 95
        ? const Color(0xFF34D399)
        : Colors.white;
    final low = m.flatLowShare;
    final top = m.topFlat();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text('${widget.title} 기어 지도'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          if (m.fronts.length > 1) ...[
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                for (final f in m.fronts.reversed)
                  ButtonSegment(
                    value: f,
                    label: Text('평지 ${f == m.fronts.last ? '이너' : '아우터'}(${f}T) 위주'),
                  ),
              ],
              selected: {_flatFront},
              onSelectionChanged: (s) => _setFlatFront(s.first),
            ),
            if (m.flatRange(_flatFront) case (final light, final heavy, final v1, final v2)) ...[
              const SizedBox(height: 6),
              Text(
                '평지는 $_flatFront×$light~${heavy}T · 85rpm 에 ${v1.round()}~${v2.round()}km/h. '
                '이 범위를 벗어나면 다른 체인링으로 바꿔요.',
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ],
            const SizedBox(height: 10),
          ],
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (label, kmh) in _presets)
                ChoiceChip(
                  label: Text(label),
                  selected: _kmh == kmh,
                  onSelected: (_) => _preset(kmh),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _Box(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, c) {
                    final painter = GearMapPainter(
                      map: m,
                      front: _front,
                      rear: _rear,
                      kmh: _kmh,
                    );
                    return GestureDetector(
                      onTapUp: (d) {
                        final hit = painter.gearAt(d.localPosition, Size(c.maxWidth, GearMapPainter.height));
                        if (hit == null) return;
                        setState(() {
                          if (hit.$1) {
                            _front = hit.$2;
                          } else {
                            _rear = hit.$2;
                          }
                        });
                      },
                      child: CustomPaint(
                        size: Size(c.maxWidth, GearMapPainter.height),
                        painter: painter,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('속도', style: TextStyle(color: muted, fontSize: 13)),
                    Expanded(
                      child: Slider(
                        min: 8,
                        max: 40,
                        divisions: 32,
                        value: _kmh,
                        activeColor: widget.color,
                        onChanged: (v) => setState(() => _kmh = v),
                      ),
                    ),
                    SizedBox(
                      width: 64,
                      child: Text('${_kmh.round()} km/h', textAlign: TextAlign.right),
                    ),
                  ],
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '$_front × $_rear',
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '$rpm rpm',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: rpmColor),
                    ),
                    const Spacer(),
                    Text(zone.label, style: TextStyle(color: Color(zone.argb), fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '가민 표시: 앞 ${m.frontPosition(_front)} · 뒤 ${m.rearPosition(_rear)} '
                  '(뒤는 가장 큰 톱니가 1)',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
          ),
          if (low != null || top.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 12, 4, 8),
              child: Text('평지에서 내가 쓴 기어', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            _Box(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (low != null) ...[
                    Text(
                      '평지 시간의 ${(low * 100).round()}% 를 75rpm 미만이 되는 기어로 탔어요',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      low < 0.3
                          ? '평지에서는 가볍게 잘 돌리고 있어요.'
                          : switch (m.flatRange(_flatFront)) {
                              (final light, final heavy, final v1, _) =>
                                '같은 속도에서 뒤를 1~2단 가볍게(큰 톱니 쪽으로) 넣어 보세요. '
                                    '$_flatFront 위주라면 뒤 $light~${heavy}T, '
                                    '${v1.round()}km/h 아래로 느려지면 ${_flatFront == m.fronts.first ? '이너로 내려요' : '뒤를 더 큰 톱니로'}.',
                              null => '같은 속도에서 뒤를 1~2단 가볍게(큰 톱니 쪽으로) 넣어 보세요.',
                            },
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                  ],
                  for (final ((f, r), u) in top) _UseRow(map: m, front: f, rear: r, use: u),
                  const SizedBox(height: 6),
                  Text(
                    '평균 속도는 그 기어로 평지를 달린 거리 ÷ 시간이에요. 페달을 멈춘 시간도 섞여 있어요.',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            '휠 둘레 ${m.circumferenceM}m(700×28c) 기준 계산 · 상황 구간은 그 기어를 85rpm 으로 돌릴 때 속도로 나눴어요.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _UseRow extends StatelessWidget {
  const _UseRow({required this.map, required this.front, required this.rear, required this.use});

  final GearMap map;
  final int front;
  final int rear;
  final GearComboUse use;

  @override
  Widget build(BuildContext context) {
    final v = use.flatKmh;
    final rpm = v == null ? null : map.rpm(front, rear, v).round();
    final zone = map.zone(front, rear);
    final low = rpm != null && rpm < GearMap.lowRpm && zone != GearZone.down;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text('$front×$rear', style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Color(zone.argb).withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(zone.label, style: TextStyle(color: Color(zone.argb), fontSize: 11)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              formatDuration(use.flatSec.round()),
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12),
            ),
          ),
          if (v != null)
            Text(
              '${v.toStringAsFixed(1)}km/h → ${rpm}rpm',
              style: TextStyle(
                fontSize: 12,
                color: low ? const Color(0xFFF87171) : Colors.white,
              ),
            ),
        ],
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );
}

// 뒤에서 본 구동계: 왼쪽 체인링(프레임 쪽이 작은 것), 오른쪽 카세트(바퀴 쪽이 큰 톱니).
// 톱니 아래 숫자는 톱니 수와 지금 속도의 rpm, 그 아래 띠는 선택한 체인링 기준 상황 구간
class GearMapPainter extends CustomPainter {
  GearMapPainter({required this.map, required this.front, required this.rear, required this.kmh});

  static const height = 250.0;
  static const _barW = 14.0;
  static const _ringsW = 76.0;
  static const _cy = 72.0;
  static const _selected = Color(0xFFEF9F27);

  final GearMap map;
  final int front;
  final int rear;
  final double kmh;

  // 체인링: 작은 것이 왼쪽(프레임 쪽)
  List<int> get _ringOrder => map.fronts.reversed.toList();

  double _scale() => 128 / math.max(map.fronts.first, map.rears.first);

  double _ringX(int i) => 10 + i * 30.0;

  double _cogStep(Size s) => (s.width - _ringsW - 8) / map.rears.length;

  double _cogX(Size s, int i) => _ringsW + i * _cogStep(s) + (_cogStep(s) - _barW) / 2;

  // (체인링인가, 톱니 수)
  (bool, int)? gearAt(Offset p, Size s) {
    if (p.dy > 150) return null;
    for (final (i, t) in _ringOrder.indexed) {
      final x = _ringX(i);
      if (p.dx >= x - 8 && p.dx <= x + _barW + 8) return (true, t);
    }
    if (p.dx < _ringsW) return null;
    final i = ((p.dx - _ringsW) / _cogStep(s)).floor();
    if (i < 0 || i >= map.rears.length) return null;
    return (false, map.rears[i]);
  }

  void _text(Canvas c, String s, Offset at, {double size = 10, Color? color, bool center = true, bool bold = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontSize: size,
          color: color ?? Colors.white.withValues(alpha: 0.7),
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, Offset(center ? at.dx - tp.width / 2 : at.dx, at.dy));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final k = _scale();
    final rings = _ringOrder;
    final fi = rings.indexOf(front);
    final ri = map.rears.indexOf(rear);

    // 체인
    if (fi >= 0 && ri >= 0) {
      final chain = Paint()
        ..color = _selected.withValues(alpha: 0.6)
        ..strokeWidth = 1.5;
      final fx = _ringX(fi) + _barW / 2, rx = _cogX(size, ri) + _barW / 2;
      canvas.drawLine(Offset(fx, _cy - front * k / 2), Offset(rx, _cy - rear * k / 2), chain);
      canvas.drawLine(Offset(fx, _cy + front * k / 2), Offset(rx, _cy + rear * k / 2), chain);
    }

    for (final (i, t) in rings.indexed) {
      final h = t * k, sel = t == front;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(_ringX(i), _cy - h / 2, _barW, h), const Radius.circular(4)),
        Paint()..color = sel ? _selected : const Color(0xFFB4B2A9).withValues(alpha: 0.5),
      );
      _text(canvas, '${t}T', Offset(_ringX(i) + _barW / 2, 148), bold: sel);
    }

    for (final (i, t) in map.rears.indexed) {
      final h = t * k, x = _cogX(size, i), sel = t == rear;
      final rpm = map.rpm(front, t, kmh);
      final c = sel
          ? _selected
          : rpm < 70
          ? const Color(0xFFF09595)
          : rpm >= 80 && rpm <= 95
          ? const Color(0xFF5DCAA5)
          : const Color(0xFFB4B2A9);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, _cy - h / 2, _barW, h), const Radius.circular(4)),
        Paint()..color = c.withValues(alpha: sel ? 1 : 0.75),
      );
      _text(canvas, '$t', Offset(x + _barW / 2, 148), bold: sel);
      _text(canvas, '${rpm.round()}', Offset(x + _barW / 2, 162), color: Colors.white.withValues(alpha: 0.5));
    }
    _text(canvas, '톱니', Offset(_ringsW - 6, 148), center: false, color: Colors.white.withValues(alpha: 0.4));
    _text(canvas, 'rpm', Offset(_ringsW - 6, 162), center: false, color: Colors.white.withValues(alpha: 0.4));

    // 상황 띠: 같은 구간인 톱니끼리 묶음
    const bandY = 182.0, bandH = 24.0;
    var start = 0;
    for (var i = 1; i <= map.rears.length; i++) {
      final z = map.zone(front, map.rears[start]);
      if (i < map.rears.length && map.zone(front, map.rears[i]) == z) continue;
      final step = _cogStep(size);
      final left = _ringsW + start * step + 1, w = (i - start) * step - 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, bandY, w, bandH), const Radius.circular(4)),
        Paint()..color = Color(z.argb).withValues(alpha: z == GearZone.avoid ? 0.35 : 0.8),
      );
      final label = w >= z.label.length * 10 ? z.label : z.label.substring(0, math.min(2, z.label.length));
      _text(canvas, label, Offset(left + w / 2, bandY + 6), color: const Color(0xFF1F1F1F), bold: true);
      start = i;
    }
    _text(canvas, '앞 ${front}T', Offset(4, bandY + 6), center: false, color: Colors.white.withValues(alpha: 0.6));

    _text(canvas, '← 바퀴 쪽 · 가벼움', Offset(_ringsW, 222), center: false, color: Colors.white.withValues(alpha: 0.45));
    final tp = TextPainter(
      text: TextSpan(text: '무거움 →', style: TextStyle(fontSize: 10, color: Colors.white.withValues(alpha: 0.45))),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(size.width - tp.width - 4, 222));
  }

  @override
  bool shouldRepaint(GearMapPainter old) =>
      old.front != front || old.rear != rear || old.kmh != kmh || old.map != map;
}

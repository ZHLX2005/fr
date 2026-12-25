// lib/lab/demos/draw_guess_lua/draw_guess_board.dart
//
// 你画我猜 —— 画板绘制层：CustomPainter（还原服务端权威笔迹 + 本地正在画的
// 乐观笔迹）+ 手势捕获（指针事件原样回调给宿主）。
//
// 坐标约定：服务端存归一化 0..1；渲染时乘回画布像素尺寸。换设备/换屏宽自然适配。
// 笔迹缓冲由宿主页面 State 持有（本组件无静态可变状态）。

import 'package:flutter/material.dart';

import 'draw_guess_engine.dart';

/// 画板：渲染权威笔迹 + 捕获画手手势。
class DgBoard extends StatelessWidget {
  const DgBoard({
    super.key,
    required this.strokes,
    this.liveStroke,
    required this.canDraw,
    required this.onPanStart,
    required this.onPanMove,
    required this.onPanEnd,
    required this.onPanCancel,
    this.backgroundColor,
  });

  /// 服务端权威笔迹（c.paths[]）。
  final List<DgStroke> strokes;

  /// 本地正在画的乐观笔迹（画手独有；像素坐标，尚未上报）。
  final List<double>? liveStroke;

  /// 是否允许作画（画手 + drawing 子阶段）。
  final bool canDraw;

  /// 指针按下（localPosition 相对画板）。
  final void Function(Offset pos) onPanStart;

  /// 指针移动。
  final void Function(Offset pos) onPanMove;

  /// 指针抬起。
  final VoidCallback onPanEnd;

  /// 手势被系统打断（滚动手势竞争等）。
  final VoidCallback onPanCancel;

  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 4 / 3,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _DgPainter(
                    strokes: strokes,
                    liveStroke: liveStroke,
                    background:
                        backgroundColor ?? Theme.of(context).colorScheme.surface,
                  ),
                ),
              ),
              if (canDraw)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (d) => onPanStart(d.localPosition),
                    onPanUpdate: (d) => onPanMove(d.localPosition),
                    onPanEnd: (_) => onPanEnd(),
                    onPanCancel: onPanCancel,
                  ),
                ),
            ],
          ),
        );
  }
}

class _DgPainter extends CustomPainter {
  _DgPainter({
    required this.strokes,
    this.liveStroke,
    required this.background,
  });

  final List<DgStroke> strokes;
  final List<double>? liveStroke;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = background;
    canvas.drawRect(Offset.zero & size, bg);
    for (final s in strokes) {
      _paintStroke(canvas, size, s.points, s.color, s.width);
    }
    final live = liveStroke;
    if (live != null && live.length >= 4) {
      _paintStroke(canvas, size, live, 0xFF000000, 4.0);
    }
  }

  void _paintStroke(
    Canvas canvas,
    Size size,
    List<double> points,
    int color,
    double width,
  ) {
    if (points.length < 4) return;
    final paint = Paint()
      ..color = Color(color)
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..moveTo(points[0] * size.width, points[1] * size.height);
    for (var i = 2; i + 1 < points.length; i += 2) {
      path.lineTo(points[i] * size.width, points[i + 1] * size.height);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _DgPainter old) =>
      old.background != background ||
      !identical(old.liveStroke, liveStroke) ||
      old.strokes.length != strokes.length ||
      _strokesChanged(old.strokes, strokes);

  static bool _strokesChanged(List<DgStroke> a, List<DgStroke> b) {
    if (a.isEmpty && b.isEmpty) return false;
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (a[i].points.length != b[i].points.length ||
          a[i].color != b[i].color) {
        return true;
      }
    }
    return false;
  }
}

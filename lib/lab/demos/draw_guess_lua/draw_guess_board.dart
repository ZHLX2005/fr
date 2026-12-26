// lib/lab/demos/draw_guess_lua/draw_guess_board.dart
//
// 你画我猜 —— 画板绘制层：CustomPainter（还原服务端权威笔迹 + 本地正在画的
// 乐观笔迹）+ 手势捕获（指针事件原样回调给宿主）。
//
// 坐标约定：服务端存归一化 0..1；渲染时乘回画布像素尺寸。换设备/换屏宽自然适配。
// 笔迹缓冲由宿主页面 State 持有（本组件无静态可变状态）。
//
// #142 r4 卡顿修复（参考 drawguess CanvasController：高频指针事件只重画
// 笔迹层，绝不触发整页 rebuild）：
//   - RepaintBoundary 把画板从页面级重绘里隔离出来；
//   - 乐观笔迹走 ValueNotifier<List<double>>，onPanMove 只 notify 画板，
//     宿主 setState 不再被每个指针移动调用；
//   - 权威笔迹用 List.identity 相等性短路（服务端快照里 paths 引用未变
//     时不重画）；
//   - 单点（点击/起点=终点）画成圆点，与 drawguess「lone tap → dot」一致。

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
  final ValueNotifier<List<double>?>? liveStroke;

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
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          children: [
            // RepaintBoundary：指针高频重画只落在这层，页面其余部分不跟着重绘；
            // painter 的 repaint 挂 liveStroke 通知器 —— 指针移动只触发画板层重画。
            //
            // #147：CustomPaint 无 child 时在 Stack 的 loose 约束下布局为 0×0
            // （painter 收到 size=Size.zero，全部笔迹乘 0 画在原点被裁掉）——
            // 表现为「画手能上报笔迹但所有人（含画手自己）都看不到画布」。
            // 补一个 SizedBox.expand child 让画板层撑满 Stack 实际尺寸。
            RepaintBoundary(
              child: CustomPaint(
                painter: _DgPainter(
                  repaint: liveStroke,
                  strokes: strokes,
                  liveStroke: liveStroke,
                  background:
                      backgroundColor ?? Theme.of(context).colorScheme.surface,
                ),
                child: const SizedBox.expand(),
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
      ),
    );
  }
}

class _DgPainter extends CustomPainter {
  _DgPainter({
    this.repaint,
    required this.strokes,
    this.liveStroke,
    required this.background,
  }) : super(repaint: repaint);

  /// 乐观笔迹通知器：值变化只触发本层 repaint，不走 setState。
  final ValueNotifier<List<double>?>? repaint;

  final List<DgStroke> strokes;
  final ValueNotifier<List<double>?>? liveStroke;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = background;
    canvas.drawRect(Offset.zero & size, bg);
    for (final s in strokes) {
      _paintStroke(canvas, size, s.points, s.color, s.width);
    }
    final live = liveStroke?.value;
    if (live != null && live.length >= 2) {
      // 单点/tap → 圆点（零长度线段在部分后端画不出来）
      if (live.length == 2) {
        final dot = Paint()..color = const Color(0xFF000000);
        canvas.drawCircle(
          Offset(live[0] * size.width, live[1] * size.height),
          2.0,
          dot,
        );
      } else {
        _paintStroke(canvas, size, live, 0xFF000000, 4.0);
      }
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
  bool shouldRepaint(covariant _DgPainter old) {
    if (old.background != background) return true;
    if (!identical(old.liveStroke, liveStroke)) return true;
    // liveStroke.value 的变化走 CustomPaint.repaint（listenable），不进这里
    return _strokesChanged(old.strokes, strokes);
  }

  static bool _strokesChanged(List<DgStroke> a, List<DgStroke> b) {
    if (identical(a, b)) return false;
    if (a.isEmpty && b.isEmpty) return false;
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i]) &&
          (a[i].points.length != b[i].points.length ||
              a[i].color != b[i].color)) {
        return true;
      }
    }
    return false;
  }
}

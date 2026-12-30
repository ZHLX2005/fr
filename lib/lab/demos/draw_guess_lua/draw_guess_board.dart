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
//   - 权威笔迹用 List.identity 相等性短路（服务端快照里 paths 引用未变
//     时不重画）；
//   - 单点（点击/起点=终点）画成圆点，与 drawguess「lone tap → dot」一致。
//
// #172 r1 分层重绘（笔迹流畅度）：
//   画板拆成**两层**——静态层（权威笔迹 + 本地待确认尾段）与实时层（正在画的
//   这一笔），各自独立重绘：
//   - 实时层挂在 `DgLiveStroke`（ChangeNotifier）上，指针每移动一次只重画
//     实时层（几十个点），静态层（可能上万点）原样复用 → 单帧成本与板上
//     历史笔迹量无关；
//   - 旧实现把「静态 + 实时」画在同一层，指针移动一次要重画全板笔迹，
//     长局越画越卡；
//   - 实时层只画**服务端尚未确认**的那一段（`DgLiveStroke.confirmedPoints`
//     之后的点），已确认的前缀由静态层画 → 两层不重叠、不出现「双线/变粗」。
//
// #172 r1 乐观笔迹不再变色/不走形：
//   旧实现的实时笔迹按「归一化坐标」去乘画布尺寸，而实时点其实是**像素**
//   坐标 → 本地预览的位置与粗细都是错的；颜色还写死黑色 → 回包后变色闪一下。
//   现在实时层与静态层统一走归一化（同一套换算），颜色/线宽取真实笔刷值。

import 'package:flutter/material.dart';

import 'draw_guess_engine.dart';

/// 画板：渲染权威笔迹 + 捕获画手手势。
class DgBoard extends StatelessWidget {
  const DgBoard({
    super.key,
    required this.strokes,
    this.localStrokes = const [],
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

  /// 本地已上报、服务端尚未确认的笔画**尾段**（归一化坐标）。
  ///
  /// 画手本地立刻能看到自己刚画的笔迹（不等网络回包），服务端确认后由权威
  /// path 接手，尾段自动消失 → 全程既不闪断也不重影。
  final List<DgStroke> localStrokes;

  /// 本地正在画的乐观笔迹（画手独有；像素坐标）。
  final DgLiveStroke? liveStroke;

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
    final live = liveStroke;
    return AspectRatio(
      aspectRatio: 4 / 3,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          children: [
            // ── 静态层：权威笔迹 + 本地待确认尾段 ──
            // RepaintBoundary：指针高频重画只落在这层，页面其余部分不跟着重绘。
            //
            // #147：CustomPaint 无 child 时在 Stack 的 loose 约束下布局为 0×0
            // （painter 收到 size=Size.zero，全部笔迹乘 0 画在原点被裁掉）——
            // 表现为「画手能上报笔迹但所有人（含画手自己）都看不到画布」。
            // 补一个 SizedBox.expand child 让画板层撑满 Stack 实际尺寸。
            RepaintBoundary(
              child: CustomPaint(
                painter: _DgStaticPainter(
                  strokes: strokes,
                  localStrokes: localStrokes,
                  background:
                      backgroundColor ?? Theme.of(context).colorScheme.surface,
                ),
                child: const SizedBox.expand(),
              ),
            ),
            // ── 实时层：正在画的这一笔（未确认段）──
            // 挂在 DgLiveStroke（ChangeNotifier）上：指针移动 → 通知 → 只重画
            // 这一层（静态层原样复用）。
            // 同样套 RepaintBoundary：否则实时层的重绘会冒泡到页面级边界，
            // 把页头/工具条/对话区一起重画（长局更明显）。
            if (live != null)
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _DgLivePainter(repaint: live, live: live),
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
      ),
    );
  }
}

/// 静态层：服务端权威笔迹 + 本地待确认尾段。
class _DgStaticPainter extends CustomPainter {
  _DgStaticPainter({
    required this.strokes,
    required this.localStrokes,
    required this.background,
  });

  final List<DgStroke> strokes;
  final List<DgStroke> localStrokes;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = background;
    canvas.drawRect(Offset.zero & size, bg);
    for (final s in strokes) {
      _paintStroke(canvas, size, s.points, s.color, s.width);
    }
    // 本地待确认尾段画在权威笔迹之上：与权威 path 首尾相接（同色同宽）。
    for (final s in localStrokes) {
      _paintStroke(canvas, size, s.points, s.color, s.width);
    }
  }

  @override
  bool shouldRepaint(covariant _DgStaticPainter old) {
    if (old.background != background) return true;
    return _strokesChanged(old.strokes, strokes) ||
        _strokesChanged(old.localStrokes, localStrokes);
  }
}

/// 实时层：画手当前这一笔里「服务端尚未确认」的一段（像素坐标 → 归一化后绘制，
/// 与静态层同一套换算，保证已确认前缀与实时段严丝合缝）。
class _DgLivePainter extends CustomPainter {
  _DgLivePainter({required Listenable repaint, required this.live})
      : super(repaint: repaint);

  final DgLiveStroke live;

  @override
  void paint(Canvas canvas, Size size) {
    final pixels = live.pixels;
    if (pixels.length < 2) return;
    final confirmed = live.confirmedPoints;
    // 已确认前缀由静态层绘制 → 实时层从（已确认点 - 1）开始接着画，
    // 多带一个点保证两段之间不断线。
    final start = (confirmed > 0 ? confirmed - 1 : 0) * 2;
    if (start >= pixels.length) return;
    final norm = DgStroke.normalizePoints(
      pixels.sublist(start),
      width: size.width,
      height: size.height,
    );
    if (norm.length < 2) return;
    if (norm.length == 2) {
      // 单点/tap → 圆点（零长度线段在部分后端画不出来）
      final dot = Paint()..color = Color(live.color);
      canvas.drawCircle(
        Offset(norm[0] * size.width, norm[1] * size.height),
        live.width / 2,
        dot,
      );
      return;
    }
    _paintStroke(canvas, size, norm, live.color, live.width);
  }

  @override
  bool shouldRepaint(covariant _DgLivePainter old) {
    if (!identical(old.live, live)) return true;
    return old.live.confirmedPoints != live.confirmedPoints;
  }
}

/// 归一化点集 → 画布像素折线（服务端与本地共用同一套换算）。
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

bool _strokesChanged(List<DgStroke> a, List<DgStroke> b) {
  if (identical(a, b)) return false;
  if (a.isEmpty && b.isEmpty) return false;
  if (a.length != b.length) return true;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i]) &&
        (a[i].points.length != b[i].points.length ||
            a[i].color != b[i].color ||
            a[i].width != b[i].width)) {
      return true;
    }
  }
  return false;
}

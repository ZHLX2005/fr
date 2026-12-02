// 豌豆荚品牌图形（矢量 + Q 弹动效）。
//
// 直接对应设计稿 pea_pod_splash.svg 的几何：viewport 448，豆荚一条 10 段三次贝塞尔，
// 内部 clip 到豆荚轮廓后画三层豆窝 + 三颗豆 + 豆上白点高光。
// 坐标与 Android 侧 res/drawable/splash_peapod_*.xml 逐一相同（含设计稿自带的
// 偏左上摆位），所以同一个品牌图形在「冷启动图标」与「设置页页头」看起来是同一个。
//
// 动效：豆荚本身做 squash & stretch（jelly），三颗豆按 0 / 10% / 20% 的相位错峰
// Q 弹（pop）。原稿 2.8s 循环，这里压缩成单次 1.3s。
//
// 播放策略（页头用法）：
//   autoPlay = false 时**不自己播**，只在被点按时从 0 播到 1 一次，播完停在
//   终态 —— 而终态与首帧的关键帧完全相同（jelly 0/1.000/1.000、pop 1.00），
//   所以「播完」与「暂停」在像素上是同一个静止画面，不会留下夸张的收尾姿势。
//   这也正是「专业软件不该在自己首页放会动的 SVG」的落地方式：默认静止，
//   动效只在用户主动点它时发生。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pea_pod_palette.dart';

/// 豆荚轮廓（顺时针，起点在左下）
final Path _podPath = Path()
  ..moveTo(104, 328)
  ..cubicTo(64, 309, 70, 263, 92, 231)
  ..cubicTo(111, 204, 145, 198, 169, 180)
  ..cubicTo(190, 164, 196, 136, 221, 116)
  ..cubicTo(246, 95, 266, 94, 282, 73)
  ..cubicTo(302, 45, 320, 52, 337, 63)
  ..cubicTo(348, 70, 345, 81, 331, 80)
  ..cubicTo(316, 77, 309, 91, 319, 111)
  ..cubicTo(341, 151, 343, 192, 325, 233)
  ..cubicTo(303, 281, 267, 321, 221, 344)
  ..cubicTo(179, 365, 129, 366, 104, 328)
  ..close();

/// 豆荚上沿的白色高光带
final Path _highlightPath = Path()
  ..moveTo(103, 329)
  ..cubicTo(127, 341, 161, 337, 190, 326)
  ..cubicTo(229, 311, 264, 286, 291, 257)
  ..cubicTo(317, 228, 332, 190, 328, 153)
  ..cubicTo(327, 143, 321, 141, 317, 153)
  ..cubicTo(307, 173, 293, 175, 274, 182)
  ..cubicTo(256, 190, 249, 206, 246, 224)
  ..cubicTo(241, 244, 224, 242, 210, 250)
  ..cubicTo(193, 261, 184, 277, 163, 278)
  ..cubicTo(143, 279, 129, 291, 123, 309)
  ..cubicTo(119, 321, 111, 325, 103, 329)
  ..close();

class _Circle {
  const _Circle(this.cx, this.cy, this.radius);
  final double cx;
  final double cy;
  final double radius;
}

/// 豆窝（托住豆子的同色系深色底）
const List<_Circle> _hollows = [
  _Circle(165, 305, 36),
  _Circle(231, 272, 36),
  _Circle(284, 219, 34),
];

/// 三颗豆（从下往上）
const List<_Circle> _dots = [
  _Circle(165, 305, 30),
  _Circle(231, 272, 30),
  _Circle(284, 219, 28),
];

/// 豆荚 squash & stretch 关键帧：(进度, 竖向位移, 横向缩放, 纵向缩放)
const List<(double, double, double, double)> _jellyFrames = [
  (0.00, 0, 1.000, 1.000),
  (0.08, 7, 1.060, 0.910),
  (0.17, -12, 0.940, 1.080),
  (0.27, 4, 1.025, 0.975),
  (0.37, -3, 0.990, 1.015),
  (0.48, 0, 1.000, 1.000),
  (0.88, 0, 1.000, 1.000),
  (0.92, 2, 1.015, 0.985),
  (1.00, 0, 1.000, 1.000),
];

/// 单颗豆的 pop 关键帧；三颗豆共用，靠相位偏移错开
const List<(double, double)> _popFrames = [
  (0.00, 1.00),
  (0.10, 1.00),
  (0.17, 1.13),
  (0.25, 0.93),
  (0.33, 1.04),
  (0.42, 1.00),
  (1.00, 1.00),
];

/// 内容相对画布的占比：448 画布内画 305.1 单位的内容。
///
/// 位置不做平移：设计稿把 bbox（305.1 单位，中心 209.2/205.9）摆在画布偏左上
/// 14.8/18.1 单位处，让斜向豆荚的视觉重心落在画布中心。若按 bbox 做几何居中，
/// 图形看起来会整体偏左下 —— 这一偏移是设计意图，不要「修正」。
const double _contentScale = 0.7647;

double _lerp(double a, double b, double t) => a + (b - a) * t;

(double, double, double) _jellyAt(double t) {
  for (var i = 0; i < _jellyFrames.length - 1; i++) {
    final (t0, dy0, sx0, sy0) = _jellyFrames[i];
    final (t1, dy1, sx1, sy1) = _jellyFrames[i + 1];
    if (t <= t1) {
      final span = t1 - t0;
      final k = span <= 0 ? 0.0 : ((t - t0) / span).clamp(0.0, 1.0);
      // 原稿用 cubic-bezier(.36,.07,.19,.97)，easeInOut 的观感与之接近
      final e = Curves.easeInOut.transform(k);
      return (_lerp(dy0, dy1, e), _lerp(sx0, sx1, e), _lerp(sy0, sy1, e));
    }
  }
  final (_, dy, sx, sy) = _jellyFrames.last;
  return (dy, sx, sy);
}

double _popAt(double t, double phase) {
  final p = (t - phase).clamp(0.0, 1.0);
  for (var i = 0; i < _popFrames.length - 1; i++) {
    final (t0, s0) = _popFrames[i];
    final (t1, s1) = _popFrames[i + 1];
    if (p <= t1) {
      final span = t1 - t0;
      final k = span <= 0 ? 0.0 : ((p - t0) / span).clamp(0.0, 1.0);
      return _lerp(s0, s1, Curves.easeInOut.transform(k));
    }
  }
  return _popFrames.last.$2;
}

/// 豆荚品牌图形。
///
/// [size] 是**画布**边长，实际内容（bbox）边长 = size × [contentRatio]（≈0.52），
/// 视觉重心在画布中心 —— 取尺寸时按内容算，别把画布当内容。
class PeaPodArt extends StatefulWidget {
  const PeaPodArt({
    super.key,
    required this.palette,
    this.size = 44,
    this.duration = const Duration(milliseconds: 1300),
    this.autoPlay = false,
    this.onPlay,
  });

  final PeaPodPalette palette;
  final double size;
  final Duration duration;

  /// 内容（bbox 305.1 单位）边长占画布边长的比例。
  /// 想要「内容像标题一样高」时用 size = 目标高度 / contentRatio。
  static const double contentRatio = 305.1 * _contentScale / 448;

  /// 可见内容距画布左沿的留白占画布边长的比例。
  ///
  /// 画布是 448 的 viewport，而豆荚实际占据横向 206/448、左沿距画布左沿
  /// 106/448 —— 即左右共有约 24% 的透明留白。把本组件摆在页面左边距时，
  /// 需要往左补偿这么多，可见左沿才会与正文对齐（否则看着比正文缩进一截）。
  static const double contentLeftInsetRatio = 106 / 448;

  /// 可见内容右沿之后的透明留白占画布边长的比例（与 [contentLeftInsetRatio] 成对）。
  ///
  /// 豆荚是斜向图形，水平可见宽度比 contentRatio 的对角线口径窄：path 曲线
  /// 极值实测 74.7 → 343.7（局部 448 坐标），经内容缩放映射后可见右沿在
  /// 画布 70.43% 处 → 右侧透明 29.57%。
  ///
  /// lockup 排版用「净透明」= 左补偿位移 + 右透明 = 0.2366 + 0.2957 ≈ 0.5323：
  /// 字标左移 artSize × 0.5323 后，再留 gap 即为墨迹级可见间距。
  static const double contentRightInsetRatio = 1 - 0.7043;

  /// true：挂载即播一轮（历史启动页用法）。
  /// false：默认静止，点按才播一轮，播完回到静止。
  final bool autoPlay;

  /// 点按播动效时的回调（autoPlay 挂载播不触发）。设置页头用它让
  /// 「第四颗豆」句点与豆荚 Q 弹同步跳出，见 fr_wordmark.dart。
  final VoidCallback? onPlay;

  @override
  State<PeaPodArt> createState() => _PeaPodArtState();
}

class _PeaPodArtState extends State<PeaPodArt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  @override
  void initState() {
    super.initState();
    if (widget.autoPlay) _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _play() {
    HapticFeedback.selectionClick();
    _controller.forward(from: 0);
    widget.onPlay?.call();
  }

  @override
  Widget build(BuildContext context) {
    final art = SizedBox.square(
      dimension: widget.size,
      child: CustomPaint(
        painter: _PeaPodPainter(progress: _controller, palette: widget.palette),
      ),
    );

    if (widget.autoPlay) return art;

    // 点按播放：捕获整块画布（含内容外的留白），命中面积比图形本身大。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _play,
      child: art,
    );
  }
}

class _PeaPodPainter extends CustomPainter {
  _PeaPodPainter({required this.progress, required this.palette})
    : super(repaint: progress);

  final Animation<double> progress;
  final PeaPodPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;

    canvas.save();
    // 先把 448 的 viewport 铺满画布，再围绕 viewport 中心做内容缩放。
    // 注意不能直接 canvas.scale(size/448 * _contentScale)：Canvas.scale 以原点为基准，
    // 那样内容会整体缩到画布左上角（实测偏出 39dp），而 Android 的 vector group
    // 是围绕 pivot 缩放的、天然居中 —— 两边必须用同一种基准才对得上。
    canvas.scale(size.width / 448.0);
    canvas.translate(224, 224);
    canvas.scale(_contentScale);
    canvas.translate(-224, -224);

    // jelly：先按 bbox 中心 (224,224) 缩放，再整体竖向位移
    final (dy, sx, sy) = _jellyAt(t);
    canvas.translate(0, dy);
    canvas.translate(224, 224);
    canvas.scale(sx, sy);
    canvas.translate(-224, -224);

    canvas.drawPath(_podPath, Paint()..color = palette.pod);

    canvas.drawPath(
      _highlightPath,
      Paint()..color = Colors.white.withValues(alpha: palette.highlightOpacity),
    );

    // 豆窝与豆全部裁在豆荚轮廓内，避免 pop 时溢出边缘
    canvas.save();
    canvas.clipPath(_podPath);

    final hollowPaint = Paint()..color = palette.hollow;
    for (final c in _hollows) {
      canvas.drawCircle(Offset(c.cx, c.cy), c.radius, hollowPaint);
    }

    for (var i = 0; i < _dots.length; i++) {
      final dot = _dots[i];
      final pop = _popAt(t, i * 0.10);
      canvas.save();
      canvas.translate(dot.cx, dot.cy);
      canvas.scale(pop);
      canvas.translate(-dot.cx, -dot.cy);

      canvas.drawCircle(
        Offset(dot.cx, dot.cy),
        dot.radius,
        Paint()..color = palette.dots[i],
      );

      if (palette.hasDotGlints) {
        final big = dot.radius >= 30;
        canvas.drawCircle(
          Offset(dot.cx - (big ? 10 : 9.5), dot.cy - (big ? 10 : 9.5)),
          big ? 6 : 5.5,
          Paint()..color = Colors.white.withValues(alpha: 0.8),
        );
      }
      canvas.restore();
    }

    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PeaPodPainter oldDelegate) =>
      oldDelegate.palette != palette;
}

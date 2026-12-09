// lib/lab/demos/doudizhu_lua/ddz_hand_geometry.dart
//
// 手牌扇形排布的几何 + 命中计算（纯函数，无 Flutter 依赖，便于单测）。
//
// 抽出来的原因：滑动连选 / 连取消的命中判定是纯 x 轴计算，混在 widget 里
// 没法单测；而它一旦算错（差一张牌）就是「选不中 / 误选」的体验 bug。
//
// 排布：n 张牌从 startX 起每张左缘相距 step，牌宽 cardWidth，
// 整体宽度 totalWidth = cardWidth + step * (n - 1)，在可用宽度里居中。

/// 手牌排布几何。
class DdzHandGeometry {
  const DdzHandGeometry({
    required this.count,
    required this.cardWidth,
    required this.step,
    required this.startX,
    required this.totalWidth,
    required this.lift,
    required this.cardHeight,
  });

  /// 按可用宽度 [maxWidth] 排 [count] 张牌（与原 _HandFan 的算法一致）。
  factory DdzHandGeometry.of(double maxWidth, int count) {
    if (count <= 0) {
      return const DdzHandGeometry(
        count: 0,
        cardWidth: 0,
        step: 0,
        startX: 0,
        totalWidth: 0,
        lift: 0,
        cardHeight: 0,
      );
    }
    final cardWidth = (maxWidth / count * 1.55).clamp(30.0, 58.0);
    var step = cardWidth * 0.62;
    if (count > 1) {
      final maxStep = (maxWidth - cardWidth) / (count - 1);
      if (step > maxStep) step = maxStep;
    }
    final totalWidth = cardWidth + step * (count - 1);
    return DdzHandGeometry(
      count: count,
      cardWidth: cardWidth,
      step: step,
      startX: (maxWidth - totalWidth) / 2,
      totalWidth: totalWidth,
      lift: cardWidth * 0.18,
      cardHeight: cardWidth * 1.42,
    );
  }

  /// 牌数。
  final int count;

  /// 单张牌宽。
  final double cardWidth;

  /// 相邻两张牌左缘间距。
  final double step;

  /// 第一张牌左缘的 x。
  final double startX;

  /// 牌堆整体宽度。
  final double totalWidth;

  /// 选中时抬起的高度。
  final double lift;

  /// 单张牌高。
  final double cardHeight;

  /// 第 [index] 张牌左缘的 x。
  double leftOf(int index) => startX + index * step;

  /// x 轴 [dx] 落在第几张牌上（0 起）。
  ///
  /// 取「左缘不晚于 dx 的最后一张」。牌堆左右两侧的空白默认返回 null
  /// （单点空白处不该误选）；[clamp] 为 true 时越界算到首 / 末张
  /// ——滑动拖出牌堆时仍要把沿途的牌带上。
  int? indexAt(double dx, {bool clamp = false}) {
    if (count == 0) return null;
    final rel = dx - startX;
    if (rel < 0 || rel > totalWidth) {
      if (!clamp) return null;
      return rel < 0 ? 0 : count - 1;
    }
    if (step <= 0) return 0;
    return (rel / step).floor().clamp(0, count - 1);
  }
}

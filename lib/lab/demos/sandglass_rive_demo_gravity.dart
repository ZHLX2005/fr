import 'dart:math' as math;

/// 传感器平面向量的数学映射（不依赖 Flutter / 传感器硬件，便于单测）。
///
/// [right] / [down] 是已经按平台符号归一到屏幕坐标的重力分量。
/// 返回 `(gravityX, gravityY)`：写入沙图的向量形式，模长由沙图脚本推导。
List<double> sandgravityVector({
  required double right,
  required double down,
  double alpha = 0.18,
  double deadZone = 0.02,
  double previousRight = 0,
  double previousDown = 0,
}) {
  if (!right.isFinite || !down.isFinite) {
    return [previousRight, previousDown];
  }
  // 先按原始模长限幅，再做低通：模长始终保持在 0...1。
  final rawMag = math.sqrt(right * right + down * down);
  final double inputRight;
  final double inputDown;
  if (rawMag > 1) {
    inputRight = right / rawMag;
    inputDown = down / rawMag;
  } else {
    inputRight = right;
    inputDown = down;
  }

  final filteredRight = previousRight + (inputRight - previousRight) * alpha;
  final filteredDown = previousDown + (inputDown - previousDown) * alpha;
  final mag = math.sqrt(
    filteredRight * filteredRight + filteredDown * filteredDown,
  );
  if (mag < deadZone) return [0, 0];
  return [filteredRight, filteredDown];
}

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/sandglass_rive_demo_gravity.dart';

/// 沙图脚本的镜像约定：向量 -> gravityDeg（0=下, 90=右, 180=上, 270=左）。
double sandgravityDeg(double x, double y) {
  final deg = math.atan2(x, y) * 180 / math.pi;
  return deg < 0 ? deg + 360 : deg;
}

void main() {
  group('sandgravityVector', () {
    test('upright phone converges to straight down with modulus 1', () {
      var right = 0.0;
      var down = 0.0;
      for (var i = 0; i < 60; i++) {
        final v = sandgravityVector(
          right: 0,
          down: 1,
          previousRight: right,
          previousDown: down,
        );
        right = v[0];
        down = v[1];
      }
      expect(right, closeTo(0, 1e-6));
      expect(down, closeTo(1, 1e-3));
      expect(sandgravityDeg(right, down), closeTo(0, 1e-3));
    });

    test('tilt right maps to gravityDeg near 90', () {
      final v = sandgravityVector(
        right: 0.7071,
        down: 0.7071,
        previousRight: 0.7071,
        previousDown: 0.7071,
      );
      expect(sandgravityDeg(v[0], v[1]), closeTo(45, 0.1));
      final flat = sandgravityVector(right: 1, down: 0);
      expect(sandgravityDeg(flat[0], flat[1]), closeTo(90, 0.1));
    });

    test('dead zone collapses near-zero vector and NaN is ignored', () {
      expect(sandgravityVector(right: 0.01, down: 0), [0, 0]);
      expect(
        sandgravityVector(right: double.nan, down: 1, previousRight: 0.3, previousDown: 0.4),
        [0.3, 0.4],
      );
    });

    test('over-unity magnitude is clamped and converges to 1', () {
      var x = 0.0;
      var y = 0.0;
      for (var i = 0; i < 60; i++) {
        final v = sandgravityVector(
          right: 1.5,
          down: 0,
          previousRight: x,
          previousDown: y,
        );
        x = v[0];
        y = v[1];
        expect(math.sqrt(x * x + y * y), lessThanOrEqualTo(1));
      }
      expect(x, closeTo(1, 1e-3));
      expect(y, closeTo(0, 1e-3));
    });
  });
}

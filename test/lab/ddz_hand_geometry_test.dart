import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/demos/doudizhu_lua/ddz_hand_geometry.dart';

void main() {
  group('DdzHandGeometry.of', () {
    test('17 张牌在 360 宽度内排得下且居中', () {
      final g = DdzHandGeometry.of(360, 17);
      expect(g.count, 17);
      expect(g.cardWidth, inInclusiveRange(30.0, 58.0));
      expect(g.totalWidth, lessThanOrEqualTo(360));
      expect(g.startX, greaterThanOrEqualTo(0));
      expect(g.leftOf(16) + g.cardWidth, closeTo(g.startX + g.totalWidth, 0.001));
      expect(g.cardHeight, closeTo(g.cardWidth * 1.42, 0.001));
      expect(g.lift, closeTo(g.cardWidth * 0.18, 0.001));
    });

    test('20 张牌挤在窄屏也不越界（step 被压到刚好排满）', () {
      final g = DdzHandGeometry.of(200, 20);
      expect(g.totalWidth, lessThanOrEqualTo(200));
      expect(g.step, greaterThan(0));
      expect(g.startX, greaterThanOrEqualTo(0));
    });

    test('空手牌不炸', () {
      final g = DdzHandGeometry.of(360, 0);
      expect(g.count, 0);
      expect(g.indexAt(10), isNull);
      expect(g.indexAt(10, clamp: true), isNull);
    });
  });

  group('DdzHandGeometry.indexAt', () {
    final g = DdzHandGeometry.of(360, 17);

    test('牌堆内单调递增，且每张牌左缘都命中自己', () {
      for (var i = 0; i < g.count; i++) {
        expect(g.indexAt(g.leftOf(i) + 0.01), i);
      }
      var prev = -1;
      for (var dx = g.startX; dx <= g.startX + g.totalWidth; dx += 1.0) {
        final i = g.indexAt(dx)!;
        expect(i, greaterThanOrEqualTo(prev));
        prev = i;
      }
      expect(prev, g.count - 1);
    });

    test('牌堆两侧空白默认不命中（单点空白处不该误选）', () {
      expect(g.indexAt(g.startX - 1), isNull);
      expect(g.indexAt(g.startX + g.totalWidth + 1), isNull);
    });

    test('clamp 后越界算到首 / 末张（滑动拖出牌堆仍继续生效）', () {
      expect(g.indexAt(g.startX - 50, clamp: true), 0);
      expect(g.indexAt(g.startX + g.totalWidth + 50, clamp: true), g.count - 1);
    });

    test('单张牌：牌堆内任意位置都是它自己', () {
      final one = DdzHandGeometry.of(360, 1);
      expect(one.indexAt(one.startX + 1), 0);
      expect(one.indexAt(one.startX + one.totalWidth - 1), 0);
    });
  });
}

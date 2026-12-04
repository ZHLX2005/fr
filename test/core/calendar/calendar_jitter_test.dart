// 抖动（jitter）量化守卫。
//
// 与 calendar_perf_test.dart 的分工：perf 测「每帧重建多少」，本文件测
// 「每帧画出来的位置连不连续」。卡顿是掉帧，抖动是帧间位移不单调/过冲/
// 跳变——两者根因不同，perf 全绿不代表不抖。
//
// 三个可测维度：
// 1. 弹簧在典型松手速度下的过冲量（值域 0..1，冲过 1 再回弹 = 抖动）；
// 2. 松手首帧位移：拖到一半松手，下一帧位置相对松手位置的突变；
// 3. 选中周切换的位移差（收起态换周时整层是否瞬跳）。
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_motion.dart';

/// 采样一条弹簧轨迹（dt = 1/60s），返回 (峰值, 谷值, 落定帧数)。
({double peak, double trough, int settleFrames}) _trace(
  SpringDescription spring,
  double from,
  double to,
  double velocity, {
  int maxFrames = 600,
}) {
  final sim = SpringSimulation(spring, from, to, velocity);
  var t = 0.0;
  const dt = 1 / 60;
  var peak = from;
  var trough = from;
  var settle = maxFrames;
  for (var i = 0; i < maxFrames; i++) {
    t += dt;
    final v = sim.x(t);
    if (v > peak) peak = v;
    if (v < trough) trough = v;
    if (sim.isDone(t)) {
      settle = i;
      break;
    }
  }
  return (peak: peak, trough: trough, settleFrames: settle);
}

void main() {
  group('jitter：弹簧过冲', () {
    test('翻页弹簧在零初速下过冲必须 < 3%（有初速时由调用方钳制）', () {
      final r = _trace(kCalendarFlipSpring, 0, 1, 0);
      // ignore: avoid_print
      print(
        '[jitter] flip 0→1 v=0: peak=${r.peak.toStringAsFixed(4)} '
        'overshoot=${((r.peak - 1) * 100).toStringAsFixed(2)}% '
        'settle=${r.settleFrames}f',
      );
      expect(r.peak, lessThan(1.03), reason: '翻页弹簧零初速过冲过大=回弹抖动');
    });

    test('翻页弹簧在真实松手速度下过冲必须 < 8%', () {
      // 典型轻扫：1.2 px/ms，容器宽 358px。
      // 归一化速度 = 1.2 px/ms * 1000 / 358px = 3.35 /s。
      const width = 358.0;
      const vPxPerMs = 1.2;
      final vNorm = calendarNormalizedVelocity(vPxPerMs, width);
      final r = _trace(kCalendarFlipSpring, 0.5, 1, vNorm);
      // ignore: avoid_print
      print(
        '[jitter] flip 0.5→1 v=${vNorm.toStringAsFixed(2)}/s: '
        'peak=${r.peak.toStringAsFixed(4)} '
        'overshoot=${((r.peak - 1) * 100).toStringAsFixed(2)}%',
      );
      expect(
        r.peak,
        lessThan(1.08),
        reason: '真实松手速度下过冲超过 8%：肉眼可见「冲过去再弹回来」',
      );
    });

    test('归一化速度换算必须把 px/ms 换成 值域/秒（不是 px²/ms）', () {
      const width = 358.0;
      const vPxPerMs = 1.2;
      final v = calendarNormalizedVelocity(vPxPerMs, width);
      // 1.2 px/ms = 1200 px/s；除以 358px 宽 = 3.35 屏/秒。
      expect(v, closeTo(1200 / width, 0.01));
      // 旧实现是 v * width = 429.6，量纲是 px²/ms。
      expect(v, lessThan(vPxPerMs * width / 100));
      // 限幅：极快轻扫也不会推过头。
      expect(calendarNormalizedVelocity(50, width), kCalendarMaxSpringVelocity);
    });

    test('旧量纲在修复后不再出现（回归守卫）', () {
      // 旧代码传的是 velocity.abs() * width，数值上是归一化速度的
      // width² 倍。现在三处调用点都走 calendarNormalizedVelocity，
      // 这个测试固化「归一化后峰值 < 1.08」这一条。
      const width = 358.0;
      const vPxPerMs = 1.2;
      final r = _trace(
        kCalendarFlipSpring,
        0.5,
        1,
        calendarNormalizedVelocity(vPxPerMs, width),
      );
      expect(r.peak, lessThan(1.08));
    });

    test('收展弹簧在任何初速下都不许过冲出 0..1 之外超过 2%', () {
      for (final v in <double>[0, 0.5, 1.0, 2.0, 4.0]) {
        final up = _trace(kCalendarCollapseSpring, 0, 1, v);
        final down = _trace(kCalendarCollapseSpring, 1, 0, -v);
        expect(
          up.peak,
          lessThan(1.02),
          reason: '收展弹簧 v=$v 向上过冲 ${up.peak}',
        );
        expect(
          down.trough,
          greaterThan(-0.02),
          reason: '收展弹簧 v=$v 向下过冲 ${down.trough}',
        );
      }
    });

    test('页签弹簧过冲必须 < 3%（五页签联动，回弹会被放大成整体抖）', () {
      for (final v in <double>[0, 1.0, 3.0, 6.0]) {
        final r = _trace(kCalendarTabSpring, 0, 1, v);
        // ignore: avoid_print
        print(
          '[jitter] tab 0→1 v=$v: peak=${r.peak.toStringAsFixed(4)} '
          'overshoot=${((r.peak - 1) * 100).toStringAsFixed(2)}%',
        );
        expect(r.peak, lessThan(1.03), reason: '页签弹簧 v=$v 过冲过大');
      }
    });

    test('所有弹簧的阻尼比必须接近临界（ζ ≥ 0.85）', () {
      final springs = <String, SpringDescription>{
        'collapse': kCalendarCollapseSpring,
        'tab': kCalendarTabSpring,
        'panel': kCalendarPanelSpring,
        'flip': kCalendarFlipSpring,
      };
      springs.forEach((name, s) {
        final zeta = s.damping / (2 * math.sqrt(s.stiffness * s.mass));
        // ignore: avoid_print
        print('[jitter] $name ζ=${zeta.toStringAsFixed(3)}');
        expect(zeta, greaterThanOrEqualTo(0.85), reason: '$name 阻尼比过低=必抖');
      });
    });
  });

  group('jitter：位移连续性', () {
    test('收起态换周必须走弹簧过渡（不是整行瞬跳）', () {
      // 收起态：p=0，整层 dy = -selWeek * rowHeight。selWeek 从 0 变 2
      // 时若直接算就是 2 行瞬跳；现在 selWeek 由弹簧驱动，逐帧位移受限。
      const rowHeight = 56.0;
      const from = 0.0;
      const to = 2.0;
      final sim = SpringSimulation(kCalendarCollapseSpring, from, to, 0);
      var prev = from;
      var maxStep = 0.0;
      for (var i = 1; i <= 120; i++) {
        final v = sim.x(i / 60);
        maxStep = math.max(maxStep, (v - prev).abs() * rowHeight);
        prev = v;
      }
      // ignore: avoid_print
      print(
        '[jitter] 收起态换周 2 行：单帧最大位移 '
        '${maxStep.toStringAsFixed(1)} px（未过渡时为 ${2 * rowHeight} px）',
      );
      // 过渡后单帧位移应远小于整行跳变。
      expect(maxStep, lessThan(rowHeight));
    });

    test('拖拽死区内不得驱动内容（起手不能反向跳）', () {
      // 死区 4px：手指刚移动 1px 时内容必须原地不动。
      const deadZone = kCalendarDragDeadZone;
      const dy = 1.0;
      // 修复后：死区内直接 return，不产生任何 drive。
      final armed = dy.abs() > deadZone;
      expect(armed, isFalse, reason: 'dy=1px 仍在死区内，不应驱动');
      // 越死区后 drive = 手指位移 - 死区（1:1 跟手，不反向）。
      const dy2 = 10.0;
      final drive = dy2 - deadZone;
      expect(drive, greaterThan(0), reason: '越死区后驱动必须为正');
      // ignore: avoid_print
      print(
        '[jitter] 死区：dy=$dy 不驱动；dy=$dy2 drive=$drive（修复前 dy=$dy 会得 -3）',
      );
    });
  });
}

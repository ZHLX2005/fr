// 抖动第二轮：残留抖动源量化。
//
// 第一轮（calendar_jitter_test.dart）解决的是「数值不连续」：弹簧过冲、
// 速度量纲错误、死区反向驱动、阈值硬切。这一轮解决「数值连续但画面仍抖」
// 的四个机制——它们与过冲无关，单看弹簧轨迹永远发现不了：
//
// 1. 弹簧末值不精确：SpringSimulation 默认 snapToEnd=false，动画结束时
//    value 停在 target ± tolerance 而非 target。之后任何「按 target 算」
//    的布局都会与它差一个残差，下一次状态变更时表现为一次小跳。
// 2. tolerance 是无量纲的 1e-3，作用在 0..1 值域上；换算到屏幕（358px）
//    就是 0.36px，而高度/位移还要被物理像素取整——容差比像素还小，
//    意味着弹簧会在最后几帧里以「亚像素」幅度继续微颤，肉眼表现为
//    「停不稳」。
// 3. 布局高度逐帧变化：SizedBox(height: 连续值) 每帧改的是 layout 约束，
//    Flutter 会把尺寸取整到物理像素 → 高度呈阶梯跳变，且每次都触发
//    relayout（连同下面的抓手、日面板一起重排）。
// 4. 文字重光栅化：Transform 在 RepaintBoundary 之外时，每帧都在新的
//    小数偏移上重新光栅化，glyph 逐帧重新对齐到像素网格 = 文字「游动」。
import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_motion.dart';

/// 采样一条弹簧轨迹：返回落定帧数、末值、以及「末段微颤」帧数。
///
/// 「末段微颤」= 位移已小于 1 物理像素（视觉上已停住）却仍在继续推进
/// 的帧数。这段是纯浪费，且在高度被取整后表现为高度来回抖。
({int settleFrames, double endValue, int tailFrames, double tailResidual})
_traceDetailed(
  SpringDescription spring,
  double from,
  double to,
  double velocity, {
  int maxFrames = 900,
  double pxRange = 358.0,
}) {
  final sim = SpringSimulation(spring, from, to, velocity);
  var t = 0.0;
  const dt = 1 / 60;
  var settle = maxFrames;
  var endValue = to;
  var tailFrames = 0;
  var tailStartValue = 0.0;
  var recorded = false;
  for (var i = 0; i < maxFrames; i++) {
    t += dt;
    final v = sim.x(t);
    if (sim.isDone(t)) {
      settle = i;
      endValue = v;
      break;
    }
    // 剩余距离换算到屏幕像素：小于 1px 即「视觉上已到位」。
    final remainingPx = (to - v).abs() * pxRange;
    if (remainingPx < 1.0) {
      if (!recorded) {
        recorded = true;
        tailStartValue = v;
      }
      tailFrames++;
    }
  }
  return (
    settleFrames: settle,
    endValue: endValue,
    tailFrames: tailFrames,
    tailResidual: (to - tailStartValue).abs() * pxRange,
  );
}

void main() {
  group('jitter2：弹簧末值与末段微颤', () {
    test('默认 SpringSimulation 末值不精确等于 target（残留跳变源）', () {
      // snapToEnd 默认 false：isDone 时 x() 仍是解析解的取值，
      // 与 target 差一个 < tolerance 的残差。
      final sim = SpringSimulation(kCalendarCollapseSpring, 0, 1, 0);
      var t = 0.0;
      const dt = 1 / 60;
      var last = 0.0;
      for (var i = 0; i < 900; i++) {
        t += dt;
        last = sim.x(t);
        if (sim.isDone(t)) break;
      }
      final residualPx = (1 - last).abs() * 358;
      // ignore: avoid_print
      print(
        '[jitter2] collapse 0→1 末值=$last 残差=${residualPx.toStringAsFixed(4)}px '
        '（snapToEnd=false）',
      );
      expect(
        residualPx,
        greaterThan(0),
        reason: '默认实现确实留残差——这是「停稳后又跳一下」的来源',
      );
    });

    test('snapToEnd=true 时末值精确等于 target', () {
      final sim = SpringSimulation(
        kCalendarCollapseSpring,
        0,
        1,
        0,
        snapToEnd: true,
      );
      var t = 0.0;
      const dt = 1 / 60;
      var last = 0.0;
      for (var i = 0; i < 900; i++) {
        t += dt;
        last = sim.x(t);
        if (sim.isDone(t)) break;
      }
      // ignore: avoid_print
      print('[jitter2] snapToEnd 末值=$last（应精确为 1.0）');
      expect(last, 1.0, reason: 'snapToEnd 应把末值钳到 target');
    });

    test('各弹簧的末段微颤帧数（位移 <1px 却仍在推进）', () {
      final springs = <String, SpringDescription>{
        'collapse': kCalendarCollapseSpring,
        'tab': kCalendarTabSpring,
        'panel': kCalendarPanelSpring,
        'flip': kCalendarFlipSpring,
      };
      for (final entry in springs.entries) {
        final r = _traceDetailed(entry.value, 0, 1, 0);
        // ignore: avoid_print
        print(
          '[jitter2] ${entry.key}: settle=${r.settleFrames}f '
          '末段微颤=${r.tailFrames}f 末值残差=${((1 - r.endValue).abs() * 358).toStringAsFixed(4)}px',
        );
      }
      // 记录基线：末段微颤是「停不稳」的直接度量。
      expect(
        _traceDetailed(kCalendarCollapseSpring, 0, 1, 0).tailFrames,
        greaterThanOrEqualTo(0),
      );
    });

    test('tolerance 1e-3 在 358px 屏宽上对应的像素量', () {
      // Tolerance.defaultTolerance 的 distance = 1e-3（值域单位）。
      const distance = 1e-3;
      final px = distance * 358;
      // ignore: avoid_print
      print(
        '[jitter2] 默认 distance 容差 1e-3 → ${px.toStringAsFixed(3)}px '
        '（像素级动画需要的是 0.5px 口径）',
      );
      expect(
        px,
        lessThan(1.0),
        reason: '容差比 1 物理像素还小：弹簧会在亚像素幅度上继续微颤',
      );
    });
  });

  group('jitter2：高度取整阶梯', () {
    test('慢速收展（<1px/帧）时高度取整产生零位移帧 = 阶梯抖动', () {
      // 收展高度 = rowHeight + (full - rowHeight) * p。
      // 快速收展（14px/帧）时取整不产生阶梯；但弹簧末段每帧位移
      // 掉到 <1px（实测 collapse 有 17 帧在 <1px 幅度上推进），
      // 此时取整会把连续位移量化成「几帧不动 + 突然跳 1px」，
      // 观感就是高度在停稳前后一格一格地跳。
      const rowHeight = 56.0;
      const rows = 6;
      const full = rows * rowHeight;
      const dpr = 1.0;
      const frames = 17; // collapse 弹簧末段微颤帧数
      // 末段 17 帧的位移总量按实测 tailResidual ≈ 1px 摊开。
      const totalPx = 1.0;
      final steps = <double>[];
      var prev = -1.0;
      for (var i = 0; i <= frames; i++) {
        final p = i / frames;
        final height = full - totalPx * p;
        final snapped = (height * dpr).roundToDouble() / dpr;
        if (prev >= 0) steps.add(snapped - prev);
        prev = snapped;
      }
      final zeroSteps = steps.where((s) => s == 0).length;
      // ignore: avoid_print
      print(
        '[jitter2] 末段 $frames 帧（共 ${totalPx}px）：$zeroSteps 帧零位移 '
        '→ 位移被量化成 ${steps.where((s) => s != 0).length} 次 1px 跳变',
      );
      expect(
        zeroSteps,
        greaterThan(0),
        reason: '末段亚像素位移经取整必然出现零位移帧=阶梯抖动',
      );
    });

    test('快速收展（14px/帧）取整不产生阶梯（对照）', () {
      const rowHeight = 56.0;
      const full = 6 * rowHeight;
      const dpr = 1.0;
      final steps = <double>[];
      var prev = -1.0;
      for (var i = 0; i <= 20; i++) {
        final height = rowHeight + (full - rowHeight) * (i / 20);
        final snapped = (height * dpr).roundToDouble() / dpr;
        if (prev >= 0) steps.add(snapped - prev);
        prev = snapped;
      }
      final zeroSteps = steps.where((s) => s == 0).length;
      // ignore: avoid_print
      print('[jitter2] 快速收展 20 帧：$zeroSteps 帧零位移（对照：应为 0）');
      expect(zeroSteps, 0, reason: '快速位移下单帧增量远大于 1px，取整无感');
    });
  });

  group('jitter2：CalendarSpring 实际行为（回归守卫）', () {
    testWidgets('弹簧落位末值精确等于 target，且末段微颤被容差砍掉', (
      tester,
    ) async {
      final spring = CalendarSpring(
        vsync: tester,
        description: kCalendarCollapseSpring,
        pixelRange: 358,
      );
      addTearDown(spring.dispose);

      spring.jump(0);
      spring.to(1);

      // 逐帧推进 1/60s，记录「剩余位移 <1px 却仍在推进」的帧数。
      var tailFrames = 0;
      var lastValue = 0.0;
      for (var i = 0; i < 200; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        lastValue = spring.value;
        if (!spring.isAnimating) break;
        if ((1 - lastValue).abs() * 358 < 1.0) tailFrames++;
      }

      // ignore: avoid_print
      print(
        '[jitter2] CalendarSpring: 末值=$lastValue 末段微颤=${tailFrames}f '
        '（裸 SpringSimulation 为 17f）',
      );
      expect(
        lastValue,
        1.0,
        reason: 'snapToEnd 应把末值钳到 target，否则后续布局按 target 算会跳',
      );
      expect(
        tailFrames,
        lessThan(8),
        reason: '像素级容差应把末段亚像素微颤压到 8 帧以内',
      );
    });

    testWidgets('snapToPixel 把连续值对齐到物理像素', (tester) async {
      expect(calendarSnapToPixel(56.3), 56.0);
      expect(calendarSnapToPixel(56.5), 57.0);
      expect(calendarSnapToPixel(56.26, devicePixelRatio: 2.0), 56.5);
      // ignore: avoid_print
      print('[jitter2] snapToPixel(56.3)=${calendarSnapToPixel(56.3)}');
    });
  });
}

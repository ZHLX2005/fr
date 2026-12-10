/// 日历模块动效基建：弹簧吸附、动量投射、指数阻力、平滑曲线。
///
/// 参数族移植自 docs/prototypes/calendar-capsule-nav.html（与
/// lib/lab/demos/notification_pull 同源的 SpringSimulation 参数）。
library;

import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

/// 指数摩擦惯性滑行（原型 makeKinetic 的松手感）：速度按 e^(−t/τ) 衰减，
/// 降到 [stopV] 以下判定完成。与 SpringSimulation 的区别：滑行距离
/// 由初速线性决定（≈v0·τ），不向目标吸附——适合「滚到哪儿算哪儿」
/// 的内容列表；越界/落点由调用方在 tick 里钳位与接管。
class CalendarFrictionGlide extends Simulation {
  CalendarFrictionGlide(this.x0, this.v0, {this.stopV = kCalendarGlideStopV});

  final double x0;
  final double v0;
  final double stopV;

  @override
  double dx(double time) => v0 * math.exp(-time / kCalendarGlideTau);

  @override
  double x(double time) =>
      x0 + v0 * kCalendarGlideTau * (1 - math.exp(-time / kCalendarGlideTau));

  @override
  bool isDone(double time) => dx(time).abs() < stopV;
}

/// 跟手吸附弹簧（月历收展）。
const SpringDescription kCalendarCollapseSpring = SpringDescription(
  mass: 1,
  stiffness: 205,
  damping: 29,
);

/// 胶囊页签弹簧。原 300/22（≈230ms、带回弹）手感过急；改用面板滑行的
/// 170/26（近临界阻尼）——过渡拉长且收尾柔和，五页签联动更顺。
const SpringDescription kCalendarTabSpring = SpringDescription(
  mass: 1,
  stiffness: 170,
  damping: 26,
);

/// 面板内容惯性滑行弹簧（原型 makeKinetic 同参 k170/c26）。
const SpringDescription kCalendarPanelSpring = SpringDescription(
  mass: 1,
  stiffness: 170,
  damping: 26,
);

/// 月历 / 周条翻页轮盘弹簧。
///
/// 300/28 的阻尼比只有 0.81：零初速过冲 1.3%（358px 宽 ≈ 4.6px），叠上
/// 松手速度后过冲更大——观感就是「新月份冲过头再弹回来」。提到 300/34
/// （ζ≈0.98）后过冲 < 0.1%，落位是一次收敛。
const SpringDescription kCalendarFlipSpring = SpringDescription(
  mass: 1,
  stiffness: 300,
  damping: 34,
);

/// 松手前动量投射时长（ms）。
const int kCalendarMomentumMs = 130;

/// 惯性摩擦滑行的时间常数（秒）：v(t) = v0·e^(−t/τ)，原型 makeKinetic
/// 同参（html:1560，τ≈0.32）。滑行总距离 ≈ v0·τ，明显长于 130ms 投射——
/// 快速轻扫的滑行手感与原型一致，减少「轻扫一下就被交接收起」。
const double kCalendarGlideTau = 0.32;

/// 滑行停止速度（px/s）：低于该值视为静止（原型同参）。
const double kCalendarGlideStopV = 12;

/// 指针死区（px）。
const double kCalendarDragDeadZone = 4;

/// 月历行高（收起态单周行 / 展开态每行统一高度）。
const double kCalendarRowHeight = 56;

/// 按视口挑行高（原型 `--row-h` 的三档媒体查询 + 窄屏 52）。
///
/// 高屏多给一点高度，月历不至于在大显示器上显得局促；窄屏压缩到 52
/// 让「周条 + 日面板」在手机上一屏能同时看到。
double calendarRowHeightFor(Size viewport) {
  if (viewport.width < 861) return 52;
  if (viewport.height >= 900) return 76;
  if (viewport.height >= 790) return 68;
  if (viewport.height >= 700) return 62;
  return 58;
}

double calendarClamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

/// 把逻辑像素值对齐到物理像素网格。
///
/// 逐帧动画喂给布局的高度/位移，Flutter 最终都会取整到物理像素。显式
/// 对齐让「逻辑值」与「实际尺寸」保持一致，避免文字基线在取整边界上
/// 反复跳动。设备像素比由调用方按 MediaQuery 传入（默认 1）。
double calendarSnapToPixel(double value, {double devicePixelRatio = 1.0}) {
  final dpr = devicePixelRatio <= 0 ? 1.0 : devicePixelRatio;
  return (value * dpr).roundToDouble() / dpr;
}

/// C² 连续平滑曲线（收起时非选中行的渐隐）。
double calendarSmootherstep(double t) {
  final x = calendarClamp01(t);
  return x * x * x * (x * (x * 6 - 15) + 10);
}

/// 指数阻力（通知栏 demo 同款）：位移随输入量饱和到 62px。
///
/// 月历收展**不再**用它：端点是硬边界，越界不该再推动内容（见
/// `CalendarMonthGridContent._sync`）。保留给后续「可越界」的滚动容器。
double calendarRubber(double x) => 62 * (1 - math.exp(-x / 130));

/// 列表边缘阻力：随视口高度放大（原型 makeKinetic 的 rubberWK）。
double calendarRubberView(double x, double viewport) =>
    viewport * (1 - 1 / (x * 0.55 / math.max(1.0, viewport) + 1));

/// 动量投射：按松手速度 [velocityPxPerMs] 投射 130ms 后的值。
double calendarProject(double value, double velocityPxPerMs, double range) =>
    value + velocityPxPerMs * kCalendarMomentumMs / math.max(1.0, range);

/// 指针速度（px/ms）→ 归一化弹簧初速度（值域单位/秒）。
///
/// 弹簧的值域是 0..1（1 = 翻过一整屏），而指针速度是 px/ms，两者差一个
/// 「1000ms/s ÷ 屏宽」因子。漏掉这个换算（曾写成 `v * width`）会让初速度
/// 放大 width² 倍：358px 宽、轻扫 1.2px/ms 时初速从 3.35/s 变成 429.6/s，
/// 峰值冲到 11.09 —— 表现就是松手后新月份飞过整屏再弹回来。
///
/// 归一化后仍要限幅：物理上再快的轻扫也只该「刚好落位」，超出部分
/// 只会变成过冲。
double calendarNormalizedVelocity(double velocityPxPerMs, double range) {
  final v = velocityPxPerMs.abs() * 1000 / math.max(1.0, range);
  return math.min(v, kCalendarMaxSpringVelocity);
}

/// 弹簧初速度上限（值域单位/秒）。约等于「4 屏/秒」——再快也不会让
/// 落位过程出现可见过冲。
const double kCalendarMaxSpringVelocity = 6.0;

/// 弹簧驱动器：AnimationController.unbounded + SpringSimulation。
///
/// 所有状态变化都通过 [onUpdate] 回调（内含 ValueNotifier 时即逐帧通知）。
class CalendarSpring {
  CalendarSpring({
    required TickerProvider vsync,
    required this.description,
    VoidCallback? onUpdate,
    this.pixelRange = 358,
  }) {
    _controller = AnimationController.unbounded(vsync: vsync);
    if (onUpdate != null) {
      _controller.addListener(onUpdate);
    }
  }

  final SpringDescription description;
  late final AnimationController _controller;

  /// 值域 0..1 映射到多少屏幕像素。用于把容差换算成像素口径——
  /// 默认 1e-3 的无量纲容差在 358px 上是 0.36px，弹簧会在「视觉上已停住」
  /// 之后继续微颤 13~18 帧（实测），这段正是「停不稳」的来源。
  final double pixelRange;

  /// 落位容差（屏幕像素）：位置与速度都小于半像素即视为到位。
  /// 速度口径同理——按「每秒多少像素」换算。
  Tolerance get _tolerance => Tolerance(
    distance: 0.5 / math.max(1.0, pixelRange),
    velocity: 0.5 / math.max(1.0, pixelRange) * 60,
  );

  /// 最近一次 [to] 的目标值。用于 onTick 分支判断当前弹簧的意图方向：
  /// 从 0 起步 to(1) 的首个 tick 上报 value=0（elapsed=0），若回弹分支
  /// 只看 value≤0.001 会误杀动画（此为既有 StackOverflow 的根因）。
  double? _lastToTarget;

  double get value => _controller.value;

  /// 当前速度（单位/秒，与 AnimationController.velocity 一致）。
  /// 胶囊 pill 的高速拉伸按原型 stretch=min(0.14,|v|*0.012) 由此驱动。
  double get velocity => _controller.velocity;

  bool get isAnimating => _controller.isAnimating;

  /// 最近一次 [to] 的目标；从未调用过时视为 1（朝目标吸附）。
  double get lastToTarget => _lastToTarget ?? 1;

  void jump(double value) {
    _controller.stop();
    // 同值短路：onUpdate 回调（_onTick）里常出现 jump(0) 复位，若不
    // 短路，value= 会同步 notifyListeners 重入 _onTick 造成无限递归
    // （StackOverflow）。值未变化时跳过通知即可斩断重入链。
    if (_controller.value == value) return;
    _controller.value = value;
  }

  /// 以初速度 [velocity]（单位与 value 一致）向 [target] 吸附。
  void to(double target, {double velocity = 0}) {
    _lastToTarget = target;
    _controller.animateWith(
      SpringSimulation(
        description,
        _controller.value,
        target,
        velocity,
        // 末值钳到 target：否则 value 停在 target ± 残差，之后任何
        // 「按 target 算」的布局都会与它差一个亚像素，下一次状态变更
        // 时表现为一次小跳。
        snapToEnd: true,
        tolerance: _tolerance,
      ),
    );
  }

  void stop() => _controller.stop();

  void dispose() => _controller.dispose();
}

/// 指针速度采样（8 帧窗口，px/ms）。
class CalendarVelocitySampler {
  final List<double> _times = [];
  final List<double> _positions = [];

  void reset(double position) {
    _times
      ..clear()
      ..add(_nowMs());
    _positions
      ..clear()
      ..add(position);
  }

  void add(double position) {
    _times.add(_nowMs());
    _positions.add(position);
    if (_times.length > 8) {
      _times.removeAt(0);
      _positions.removeAt(0);
    }
  }

  /// px/ms；样本不足或时间跨度过短时返回 0。
  double pxPerMs() {
    if (_times.length < 2) return 0;
    final dt = _times.last - _times.first;
    if (dt < 10) return 0;
    return (_positions.last - _positions.first) / dt;
  }

  static double _nowMs() => DateTime.now().microsecondsSinceEpoch / 1000.0;
}

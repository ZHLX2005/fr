// Layer 5: SwipeRevealStyle —— 左右滑外壳的视觉 / 手感参数。
//
// 起点是 lib/screens/ai/ai_container.dart 第 12 轮反馈后的常量；宽度分配、
// 展开态变浅与投影已在原型台里按豆包参考调过（#24 / #26 / #27），
// 手感参数（inset / opacity / 圆角 / fling / 时长）仍保持第 12 轮的值。
// 想继续试视觉时在调用点 copyWith 覆写、在沙箱里对比，别直接改默认值。
//
// 消费方：SwipeRevealShell（lib/core/ui/global/swipe_shell/）。

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';

/// 左右滑外壳的视觉与手感参数。
@immutable
class SwipeRevealStyle {
  const SwipeRevealStyle({
    this.maxSideWidth = 420,
    this.mainPeekWidth = 56,
    this.sideInset = 12,
    this.sideMinOpacity = 0.2,
    this.mainRadius = 44,
    this.mainVeilAlpha = 0.18,
    this.shadowAlpha = 0.12,
    this.shadowSecondaryAlpha = 0.16,
    this.shadowBlur = 10,
    this.shadowSecondaryBlur = 40,
    this.shadowOffset = 2,
    this.shadowSecondaryOffset = 16,
    this.duration = const Duration(milliseconds: 320),
    this.curve = Curves.easeOutCubic,
    this.flingVelocity = 500,
    this.openThreshold = 0.5,
    this.maxOverscroll = 0,
    this.overscrollResistance = 0.18,
  });

  /// 侧栏宽度上限（dp），也是侧栏「正常显示宽度」。
  ///
  /// 宽度分配规则（对齐豆包）：
  /// 1. 主卡永远至少保留 [mainPeekWidth]（只露左上角菜单钮那一竖条）；
  /// 2. 窗口变宽时，**先长侧栏**直到 [maxSideWidth]；
  /// 3. 侧栏到顶后，剩余空间才全部给主卡。
  ///
  /// 也就是窄屏 = 侧栏吃满、主卡露一竖条；宽屏 = 侧栏固定 420、右侧全留。
  final double maxSideWidth;

  /// 主卡在右侧保留的最小可见宽度（dp），默认只够露出左上角菜单钮。
  ///
  /// 窗口再窄也不会低于它（此时侧栏让位）。传 0 = 关闭该约束。
  final double mainPeekWidth;

  /// 侧栏入场时四边等距向内收缩的总量（px）。
  ///
  /// 随进度按 `(1 - t)²` 消耗：展开时从中心向四周撑开到位。
  final double sideInset;

  /// 收起态侧栏的最低不透明度（展开时线性升到 1）。
  final double sideMinOpacity;

  /// 主卡展开时的完整圆角（只作用于露出的那一侧）。
  ///
  /// 拖动一开始就固定为该值，不再随进度增长（反馈：拖动时这个角不要变化）。
  final double mainRadius;

  /// 展开态主卡整体**变浅**强度（0–1，随开合进度渐显）。
  ///
  /// 用表面色（`ColorScheme.surface`）盖在主卡内容上：亮色主题下内容被
  /// 洗淡、向背景色靠拢，而不是压暗（参考豆包）。值要克制，稍微变浅即可。
  ///
  /// 主卡内部同时被冻结：不滚动、不响应内部点击，只保留「点主卡收起」。
  final double mainVeilAlpha;

  /// 主卡第一层投影的不透明度（贴边、小而实，勾出卡片轮廓）。
  final double shadowAlpha;

  /// 主卡第二层投影的不透明度（大而虚，表达「正文在上」的抬升感）。
  final double shadowSecondaryAlpha;

  /// 主卡第一层投影模糊半径。
  final double shadowBlur;

  /// 主卡第二层投影模糊半径。
  final double shadowSecondaryBlur;

  /// 主卡第一层投影水平偏移（向主卡运动的反方向）。
  final double shadowOffset;

  /// 主卡第二层投影水平偏移。
  final double shadowSecondaryOffset;

  /// 松手后归位的时长。
  final Duration duration;

  /// 松手后归位的曲线。拖动段不套曲线，只有 animateTo 使用。
  final Curve curve;

  /// 甩动判定速度（dp/s）：超过它按甩动方向开合，否则按位置过半。
  final double flingVelocity;

  /// 位置归位阈值（0–1）。
  final double openThreshold;

  /// 允许拖过 0 / 1 的越界比例。0 = 原版硬边界。
  ///
  /// 开启后在越界段按 [overscrollResistance] 阻尼，松手再归位。
  final double maxOverscroll;

  /// 越界阻尼系数（0–1，越小越「拉不动」）。
  final double overscrollResistance;

  SwipeRevealStyle copyWith({
    double? maxSideWidth,
    double? mainPeekWidth,
    double? sideInset,
    double? sideMinOpacity,
    double? mainRadius,
    double? mainVeilAlpha,
    double? shadowAlpha,
    double? shadowSecondaryAlpha,
    double? shadowBlur,
    double? shadowSecondaryBlur,
    double? shadowOffset,
    double? shadowSecondaryOffset,
    Duration? duration,
    Curve? curve,
    double? flingVelocity,
    double? openThreshold,
    double? maxOverscroll,
    double? overscrollResistance,
  }) {
    return SwipeRevealStyle(
      maxSideWidth: maxSideWidth ?? this.maxSideWidth,
      mainPeekWidth: mainPeekWidth ?? this.mainPeekWidth,
      sideInset: sideInset ?? this.sideInset,
      sideMinOpacity: sideMinOpacity ?? this.sideMinOpacity,
      mainRadius: mainRadius ?? this.mainRadius,
      mainVeilAlpha: mainVeilAlpha ?? this.mainVeilAlpha,
      shadowAlpha: shadowAlpha ?? this.shadowAlpha,
      shadowSecondaryAlpha:
          shadowSecondaryAlpha ?? this.shadowSecondaryAlpha,
      shadowBlur: shadowBlur ?? this.shadowBlur,
      shadowSecondaryBlur: shadowSecondaryBlur ?? this.shadowSecondaryBlur,
      shadowOffset: shadowOffset ?? this.shadowOffset,
      shadowSecondaryOffset:
          shadowSecondaryOffset ?? this.shadowSecondaryOffset,
      duration: duration ?? this.duration,
      curve: curve ?? this.curve,
      flingVelocity: flingVelocity ?? this.flingVelocity,
      openThreshold: openThreshold ?? this.openThreshold,
      maxOverscroll: maxOverscroll ?? this.maxOverscroll,
      overscrollResistance:
          overscrollResistance ?? this.overscrollResistance,
    );
  }
}
// 「fr」字标 + 第四颗豆 —— fr 品牌页头 lockup 的字标部分。
//
// 构成（原型 temp/fr_brand_header.html 方向 02「第四颗豆」）：
// - 字标：Nunito ExtraBold 小写「fr」，fontSize 25 / letterSpacing -0.5 / onSurface
// - 句点：正圆 WidgetSpan（豆是正圆；字符句点有墨陷阱，形状不对），直径 0.18em，
//   颜色取豆荚调色板 dots.first，随七套主题换色
// - play()：第四颗豆弧线 —— 延迟 280ms（与豆荚第三颗豆弹出时刻同步）跳出、
//   回落、微弹一记后停回句点位置；点按行为由 PeaPodArt.onPlay 联动触发
//
// 排版注意：字标与豆荚的墨迹级间距在页头侧用 Transform.translate 补偿
// （见 app_settings_page 的 _Header），本组件不做补偿。

import 'package:flutter/material.dart';

/// 豆色句点动画时长：980ms 总长，前 28% 静止等待（280ms ≈ 豆荚 jelly 曲线里
/// 第三颗豆开始弹出的时刻），后 72% 走「跳出-回落-微弹」弧线。
const Duration kFrBeanAnimDuration = Duration(milliseconds: 980);

class FrWordmark extends StatefulWidget {
  const FrWordmark({
    super.key,
    required this.beanColor,
    this.fontSize = 25,
  });

  /// 句点颜色：传 PeaPodPalette.of(themeMode).dots.first，随主题换色。
  final Color beanColor;

  /// 字标字号；句点直径 / 左距 / 跳出高度都按它派生（em 比例见下）。
  final double fontSize;

  @override
  State<FrWordmark> createState() => FrWordmarkState();
}

class FrWordmarkState extends State<FrWordmark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: kFrBeanAnimDuration,
  );

  /// 弧线值域 [-1, 1] × [0, 0.12]：负值向上跳出，回 0 落定，正向微弹一记。
  /// 分段与原型 beanPop 关键帧一一对应（35%/65%/85% → 24.5/27.5/10 权重）。
  late final Animation<double> _arc = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 28),
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: -1.0)
          .chain(CurveTween(curve: Curves.easeOut)),
      weight: 24.5,
    ),
    TweenSequenceItem(
      tween: Tween(begin: -1.0, end: 0.0)
          .chain(CurveTween(curve: Curves.easeIn)),
      weight: 27.5,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: 0.12)
          .chain(CurveTween(curve: Curves.easeOut)),
      weight: 10,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 0.12, end: 0.0)
          .chain(CurveTween(curve: Curves.easeIn)),
      weight: 10,
    ),
  ]).animate(_ctrl);

  /// 点按豆荚时由页头经 GlobalKey 调用，句点与豆荚 Q 弹同步跳出。
  void play() => _ctrl.forward(from: 0);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final beanSize = widget.fontSize * 0.18; // 4.5 @ 25
    final jumpHeight = widget.fontSize * 0.5; // 12.5 @ 25
    final onSurface = Theme.of(context).colorScheme.onSurface;

    return Text.rich(
      TextSpan(
        text: 'fr',
        children: [
          WidgetSpan(
            // aboveBaseline：句点底边坐在基线上——与原型一致（豆落定即句点），
            // middle 会让它浮在 x 高度中央，bottom 会掉进 descent 区。
            // baseline 型对齐必须显式给 baseline（WidgetSpan assert）。
            alignment: PlaceholderAlignment.aboveBaseline,
            baseline: TextBaseline.alphabetic,
            child: Padding(
              padding: EdgeInsets.only(left: widget.fontSize * 0.1), // 2.5 @ 25
              child: AnimatedBuilder(
                animation: _arc,
                builder: (context, child) => Transform.translate(
                  offset: Offset(0, _arc.value * jumpHeight),
                  child: child,
                ),
                child: Container(
                  width: beanSize,
                  height: beanSize,
                  decoration: BoxDecoration(
                    color: widget.beanColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ],
        style: TextStyle(
          fontFamily: 'Nunito',
          fontSize: widget.fontSize,
          height: 1.0,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
          color: onSurface,
        ),
      ),
    );
  }
}

// 「fr」品牌 lockup —— 豆荚 + 字标 + 第四颗豆。
//
// 设置页页头与彩蛋菜单共用同一套几何：豆荚画布左侧自带 ~23.66% 透明留白，
// 先左移补偿让可见左沿贴齐版心；字标再按「净透明宽度」左移，最终墨迹级可见
// 间距 = [wordmarkGap]。数值推导见 pea_pod_art.dart 的
// contentLeftInsetRatio / contentRightInsetRatio 注释。
//
// 交互：豆荚点按播 Q 弹并触发 [onPlay]（页头用它联动第四颗豆）；给了
// [onPlay] 时字标本身也可点按，让「fr」整块都是同一个品牌手势区。

import 'package:flutter/material.dart';

import 'fr_wordmark.dart';
import 'pea_pod_art.dart';
import 'pea_pod_palette.dart';

class FrBrandLockup extends StatelessWidget {
  const FrBrandLockup({
    super.key,
    required this.palette,
    this.contentSize = 26,
    this.wordmarkSize = 25,
    this.wordmarkGap = 10,
    this.artKey,
    this.wordmarkKey,
    this.onPlay,
  });

  /// 豆荚调色板（随主题切换）。
  final PeaPodPalette palette;

  /// 豆荚可见内容的目标高度（画布 = contentSize / contentRatio）。
  final double contentSize;

  /// 「fr」字标字号。
  final double wordmarkSize;

  /// 字标与豆荚的墨迹级可见间距。
  final double wordmarkGap;

  /// 传给豆荚图形的 key（页头测试 / 自动化定位用）。
  final Key? artKey;

  /// 传给字标的 key；页头持有 GlobalKey 跨主题重建保住句点动画状态。
  final Key? wordmarkKey;

  /// 品牌动效回调：点豆荚或字标时触发（页头用它播第四颗豆）。
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final artSize = contentSize / PeaPodArt.contentRatio;
    final wordmarkShift =
        -(artSize *
                (PeaPodArt.contentLeftInsetRatio +
                    PeaPodArt.contentRightInsetRatio) -
            wordmarkGap);

    final wordmark = FrWordmark(
      key: wordmarkKey,
      beanColor: palette.dots.first,
      fontSize: wordmarkSize,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Transform.translate(
          offset: Offset(-artSize * PeaPodArt.contentLeftInsetRatio, 0),
          child: PeaPodArt(
            key: artKey,
            palette: palette,
            size: artSize,
            onPlay: onPlay,
          ),
        ),
        Transform.translate(
          offset: Offset(wordmarkShift, 0),
          child: onPlay == null
              ? wordmark
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onPlay,
                  child: wordmark,
                ),
        ),
      ],
    );
  }
}

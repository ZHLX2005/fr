// Layer 4: BaseSheetScaffold —— 全局底部弹层骨架。
//
// 范式来源：远程连接切布局抽屉（lib/core/remotetype/ui/rt_layout_picker.dart）
// 与设置页钉选管理弹窗（lib/screens/settings/pin_editor_sheet.dart）同款浮卡：
// 圆角卡 + 拖拽把手 + 标题行 + 内容槽；键盘弹出自动避让，高度按占屏比封顶。
// 这两处此前各存一份视觉常量（28 圆角 / 把手 36×4 / 投影 blur40），是
// 《Eb03 收敛待办》S2 待新建件 `BaseSheetScaffold` 的落点。
//
// 两型（构造函数选一）：
//   · [BaseSheetScaffold.floating]（默认）——四周留 10dp 的浮卡：四角圆角 +
//     大投影。抽屉/面板类用（布局切换、钉选管理、⋯ 溢出面板）。
//   · [BaseSheetScaffold.fullWidth] ——通栏顶贴：只圆上角、无投影。日历与
//     表单类面板用（自带 CalendarPalette 等域内配色时传 surfaceColor 等覆盖）。
//
// 键盘几何（[ignoreKeyboardGeometry]，默认 false）：
//   · false —— 老行为：整层随键盘上抬，高度按「屏高 - viewInsets - 120」压缩。
//   · true  —— 几何与键盘解耦：不上抬、不压缩，键盘直接盖住下半部分。
//     带输入框的近全屏抽屉用它（日历任务抽屉）：键盘动画期间抽屉顶边与头部
//     纹丝不动，也不再因为读 viewInsets 而每帧重建整棵表单子树。
//     正文自己需要「滚到可见」时，在 child 内用 viewInsetsOf 局部处理。
//
// 用法：
// ```dart
// showBaseSheet<void>(
//   context: context,
//   builder: (_) => const BaseSheetScaffold(
//     title: '切换布局',
//     trailing: MoreSettingsPill(),
//     child: MyContent(),
//   ),
// );
// ```
//
// 视觉约束（见《Eb02 分层契约与放置》§3.2）：颜色走 colorScheme，域内调色板
// 可经 surfaceColor / handleColor / borderColor 显式覆盖；圆角与间距走
// AppRadius / AppSpacing 语义档位；不使用 withOpacity。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../design_tokens/spacing.dart';

/// 底部弹层几何形态。
enum BaseSheetStyle {
  /// 浮卡：四周留白、四角圆角、带大投影。
  floating,

  /// 通栏：贴满屏宽、只圆上角、无投影。
  fullWidth,
}

/// 打开全局底部弹层：透明底 + 统一遮罩透明度 + 可滚动（键盘避让）。
///
/// [barrierAlpha] 默认 0.28（浮卡抽屉族口径）；通栏面板可传更轻的 0.16~0.18。
Future<T?> showBaseSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  double barrierAlpha = 0.28,
  bool isDismissible = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: barrierAlpha),
    isDismissible: isDismissible,
    builder: builder,
  );
}

/// 全局底部弹层骨架。
///
/// 内容按两种模式装配：
///   · [BaseSheetStyle.floating]——固定高度（[height] 或按 [heightFactor] 占屏
///     封顶）且 [child] 撑满剩余空间（[child] 里用 ListView / Column）；
///   · [BaseSheetStyle.fullWidth]——高度随内容自适应，[child] 自带滚动容器。
class BaseSheetScaffold extends StatelessWidget {
  const BaseSheetScaffold({
    super.key,
    required this.child,
    this.style = BaseSheetStyle.floating,
    this.title,
    this.subtitle,
    this.trailing,
    this.showHandle = true,
    this.radius,
    this.surfaceColor,
    this.handleColor,
    this.borderColor,
    this.height,
    this.heightFactor = 0.85,
    this.horizontalInset,
    this.bottomInset = 10,
    this.shrinkToContent = false,
    this.avoidKeyboard = true,
    this.ignoreKeyboardGeometry = false,
  });

  /// 通栏顶贴型：只圆上角、无投影、高度随内容。
  const BaseSheetScaffold.fullWidth({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.trailing,
    this.showHandle = true,
    this.radius,
    this.surfaceColor,
    this.handleColor,
    this.borderColor,
    this.height,
    this.horizontalInset = 0,
    this.bottomInset = 0,
    this.avoidKeyboard = true,
    this.ignoreKeyboardGeometry = false,
  }) : style = BaseSheetStyle.fullWidth,
       heightFactor = 0.85,
       shrinkToContent = false;

  /// 主体内容（浮卡型撑满剩余空间；通栏型自带滚动容器）。
  final Widget child;

  final BaseSheetStyle style;

  /// 标题行文案；为空则不渲染标题行（除非给了 [trailing]）。
  final String? title;

  /// 标题下方副标题（自行决定样式；默认 12 号 onSurfaceVariant）。
  final Widget? subtitle;

  /// 标题行右侧插槽（动作按钮、计数文本等）。
  final Widget? trailing;

  /// 拖拽把手（浮卡族签名元素）。
  final bool showHandle;

  /// 圆角；浮卡默认 28（抽屉族口径），通栏默认 26。
  final double? radius;

  /// 卡面底色；默认 colorScheme.surface（域内调色板可覆盖）。
  final Color? surfaceColor;

  /// 把手颜色；默认 colorScheme.outlineVariant。
  final Color? handleColor;

  /// 描边颜色；null = 不描边。
  final Color? borderColor;

  /// 显式高度；不给时浮卡型按 [heightFactor] 占屏封顶。
  final double? height;

  /// 浮卡型高度上限占屏比。
  final double heightFactor;

  /// 左右留白；浮卡默认 10，通栏默认 0。
  final double? horizontalInset;

  /// 底部留白（不含系统安全区与键盘）。
  final double bottomInset;

  /// 浮卡型的高度策略：false（默认）= 固定高度、[child] 撑满剩余空间；
  /// true = 高度随内容自适应（⋯ 溢出面板这类列表不长的小面板用，
  /// [child] 自带 shrinkWrap 滚动容器）。
  final bool shrinkToContent;

  /// 键盘避让：true（默认）= 弹层整体随键盘上抬；false = 由 [child] 自己
  /// 处理（面板内部已有输入区避让时关掉，避免双重顶起）。
  final bool avoidKeyboard;

  /// 键盘几何解耦：true = 抽屉的高度与位置都不随 viewInsets 变化
  /// （不上抬、不压缩），键盘直接盖住下半部分。
  ///
  /// 默认 false，保持既有弹层行为；只有自带输入框的近全屏抽屉才该打开
  /// （见 `IosSheet.edgeToEdge`）。打开后本件只订阅 `MediaQuery.sizeOf`，
  /// 键盘动画不再触发整棵子树重建——输入法唤醒时的重绘开销就落在这里。
  final bool ignoreKeyboardGeometry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isFloating = style == BaseSheetStyle.floating;
    // 忽略键盘几何时，高度策略按「撑满」处理：通栏型也能用 Expanded
    // （否则 Column 是 MainAxisSize.min，Expanded 拿不到约束）。
    final fixedHeight =
        !shrinkToContent && (isFloating || ignoreKeyboardGeometry);
    final radius = this.radius ?? (isFloating ? 28 : 26);
    final inset = horizontalInset ?? (isFloating ? 10 : 0);
    final surface = surfaceColor ?? cs.surface;
    final handle = handleColor ?? cs.outlineVariant;

    final double? computedHeight;
    final double keyboardInset;
    if (ignoreKeyboardGeometry) {
      // 只订阅尺寸：键盘每一帧的 viewInsets 变化都不再重建本件。
      final screenHeight = MediaQuery.sizeOf(context).height;
      keyboardInset = 0;
      computedHeight =
          height ?? (fixedHeight ? screenHeight * heightFactor : null);
    } else {
      final mq = MediaQuery.of(context);
      keyboardInset = avoidKeyboard ? mq.viewInsets.bottom : 0;
      // 浮卡型：占屏比封顶，并给键盘留 120dp 余量（横屏 + 键盘时差值可能为负，
      // clamp 到 0 防 BoxConstraints assert）。
      computedHeight =
          height ??
          (fixedHeight
              ? math.max(
                  0.0,
                  math.min(
                    mq.size.height * heightFactor,
                    mq.size.height - mq.viewInsets.bottom - 120,
                  ),
                )
              : null);
    }

    final titleWidget = title;
    final subtitleWidget = subtitle;
    final trailingWidget = trailing;

    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: isFloating
            ? BorderRadius.circular(radius)
            : BorderRadius.vertical(top: Radius.circular(radius)),
        border: borderColor == null ? null : Border.all(color: borderColor!),
        boxShadow: isFloating
            ? const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 40,
                  offset: Offset(0, 12),
                ),
              ]
            : null,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: fixedHeight ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showHandle) ...[
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: handle,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
            ],
            if (titleWidget != null || trailingWidget != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, AppSpacing.sm, 18, 0),
                child: Row(
                  children: [
                    if (titleWidget != null)
                      Text(
                        titleWidget,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    const Spacer(),
                    if (trailingWidget != null) trailingWidget,
                  ],
                ),
              ),
            if (subtitleWidget != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, AppSpacing.xxs, 18, 0),
                child: subtitleWidget,
              ),
            if (fixedHeight) Expanded(child: child) else child,
          ],
        ),
      ),
    );

    return Padding(
      // 键盘避让：弹层整体上抬，输入框不被键盘盖住。
      // （ignoreKeyboardGeometry 时 keyboardInset 恒为 0，顶边纹丝不动。）
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: Padding(
        padding: EdgeInsets.fromLTRB(inset, 0, inset, bottomInset),
        child: computedHeight == null
            ? card
            : SizedBox(height: computedHeight, child: card),
      ),
    );
  }
}

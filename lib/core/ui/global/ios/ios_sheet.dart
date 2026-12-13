// iOS 抽屉：左 ✕ 右 ✓ 的头 + 设置卡正文。
//
// 需求（任务 #34）：「把抽屉做成这种，左边叉叉、右边勾，正文都是设置，
// 不要再把保存按钮放到抽屉的最下面」。
//
// 形态：近全宽的浮卡（四角圆角、四周留白），头部左「✕」关闭、中间标题、
// 右「✓」确认；确认动作只在头部，正文不再放保存按钮。正文由调用方给
// （一般是一组 IosSettingsCard）。几何（浮卡 / 键盘避让 / 占屏封顶）复用
// BaseSheetScaffold，不另起一套壳。

import 'package:flutter/material.dart';

import '../../../../design_tokens/spacing.dart';
import '../sheet/main.dart';
import 'ios_circle_button.dart';

/// 抽屉头「✕」与「✓」的定位 key（widget 测试 / 探针用；文案在 tooltip 里，
/// find.text 找不到）。
const Key kIosSheetCloseKey = ValueKey('ios.sheet.close');
const Key kIosSheetConfirmKey = ValueKey('ios.sheet.confirm');

/// 打开 iOS 抽屉。遮罩默认比其他抽屉更轻（0.18），iOS 的页面式弹层不大压暗背景。
Future<T?> showIosSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double barrierAlpha = 0.18,
  bool isDismissible = true,
}) {
  return showBaseSheet<T>(
    context: context,
    barrierAlpha: barrierAlpha,
    isDismissible: isDismissible,
    builder: builder,
  );
}

/// iOS 抽屉骨架：头部（✕ / 标题 / ✓）+ 正文。
///
/// [fillHeight] 为 true 时抽屉撑到 [heightFactor] 占屏高（正文自带滚动）；
/// 为 false 时高度随正文内容自适应、封顶同为 [heightFactor]（选择器这类
/// 短面板用）。
///
/// [edgeToEdge] 为 true 时换成通栏形态：左右贴屏幕边、贴底、只圆上角、
/// 无投影、无 10dp 留白，且几何与键盘解耦（键盘弹起时顶边与头部不动，
/// 只由正文自己把输入框滚到可见）。带输入框的近全屏抽屉用它。
class IosSheet extends StatelessWidget {
  const IosSheet({
    super.key,
    required this.title,
    required this.child,
    this.onClose,
    this.onConfirm,
    this.fillHeight = true,
    this.heightFactor = 0.92,
    this.edgeToEdge = false,
    this.closeTooltip = '关闭',
    this.confirmTooltip = '保存',
    this.buttonShadow = true,
  });

  final String title;

  /// 正文。fillHeight 模式下会被放进 [Expanded]，必须是自带滚动的容器。
  final Widget child;

  /// 关闭回调；null 时默认 pop 当前抽屉（不返回值）。
  final VoidCallback? onClose;

  /// 确认回调；null 时 ✓ 呈禁用态（例如标题还没填）。
  final VoidCallback? onConfirm;

  final bool fillHeight;
  final double heightFactor;

  /// 通栏形态：贴边贴底、只圆上角、忽略键盘几何（见 [BaseSheetScaffold]）。
  final bool edgeToEdge;
  final String closeTooltip;
  final String confirmTooltip;

  /// 头部 ✕ / ✓ 圆钮是否带外投影；false = 平贴（面板要求「按钮不要阴影」）。
  final bool buttonShadow;

  @override
  Widget build(BuildContext context) {
    final header = _IosSheetHeader(
      title: title,
      onClose: onClose,
      onConfirm: onConfirm,
      closeTooltip: closeTooltip,
      confirmTooltip: confirmTooltip,
      buttonShadow: buttonShadow,
    );

    if (edgeToEdge) {
      // 通栏 + 键盘几何解耦：高度按占屏比定死，键盘不压缩、不上抬。
      return BaseSheetScaffold(
        style: BaseSheetStyle.fullWidth,
        showHandle: false,
        heightFactor: heightFactor,
        // 通栏形态的默认构造函数仍是浮卡参数，这里把左右 / 底部留白清零：
        // 抽屉贴屏幕底边与左右边，是一张连续的面。
        horizontalInset: 0,
        bottomInset: 0,
        ignoreKeyboardGeometry: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(child: child),
          ],
        ),
      );
    }

    if (fillHeight) {
      return BaseSheetScaffold(
        style: BaseSheetStyle.floating,
        showHandle: false,
        heightFactor: heightFactor,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(child: child),
          ],
        ),
      );
    }

    return BaseSheetScaffold(
      style: BaseSheetStyle.floating,
      showHandle: false,
      shrinkToContent: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * heightFactor,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

class _IosSheetHeader extends StatelessWidget {
  const _IosSheetHeader({
    required this.title,
    required this.onClose,
    required this.onConfirm,
    required this.closeTooltip,
    required this.confirmTooltip,
    required this.buttonShadow,
  });

  final String title;
  final VoidCallback? onClose;
  final VoidCallback? onConfirm;
  final String closeTooltip;
  final String confirmTooltip;
  final bool buttonShadow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          IosCircleButton(
            key: kIosSheetCloseKey,
            icon: Icons.close_rounded,
            tooltip: closeTooltip,
            shadow: buttonShadow,
            onTap: onClose ?? () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          IosCircleButton(
            key: kIosSheetConfirmKey,
            icon: Icons.check_rounded,
            variant: IosCircleButtonVariant.accent,
            tooltip: confirmTooltip,
            shadow: buttonShadow,
            onTap: onConfirm,
          ),
        ],
      ),
    );
  }
}

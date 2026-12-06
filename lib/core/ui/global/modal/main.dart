// Layer 4: Q 弹居中弹窗 —— 居中 modal 面板与三段弹簧。
//
// 与底部抽屉区分：这里走 showGeneralDialog 的居中弹窗路由（PopupRoute），
// 不是 showModalBottomSheet；弹窗从屏幕中心放大弹出，背景遮罩淡入。
//
// 动效分层（全部只跑 transform / opacity，不重建子树）：
//   1. 路由：整卡 0.84 → 1.00 缩放 + 轻微上浮，easeOutBack 过冲后回落；
//   2. 内容：品牌头 / 标题 / 分隔 / 菜单项 / 脚注按 55ms 错峰入场；
//   3. 菜单行：按下 0.97、松手 easeOutBack 回弹。
//
// MediaQuery.disableAnimations 时直接落到终态，不做内容动效。

import 'package:flutter/material.dart';

import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';

/// 居中弹窗关闭按钮的定位 key（widget 测试 / 探针用）。
const Key kSpringModalCloseKey = Key('spring-modal-close');

/// 打开 Q 弹居中弹窗。
///
/// [barrierAlpha] 默认 0.38（居中 modal 比底部抽屉更聚焦）；
/// [barrierDismissible] 为 true 时点击遮罩关闭。
Future<T?> showSpringModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double barrierAlpha = 0.38,
  bool barrierDismissible = true,
  Duration duration = const Duration(milliseconds: 380),
}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: barrierAlpha),
    transitionDuration: reduceMotion ? Duration.zero : duration,
    pageBuilder: (context, animation, secondaryAnimation) {
      return SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.lg,
            ),
            child: builder(context),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final t = animation.value;
          final reversing = animation.status == AnimationStatus.reverse;
          final spring = reversing
              ? Curves.easeInCubic.transform(t)
              : Curves.easeOutBack.transform(t);
          final fade = reversing
              ? Curves.easeIn.transform(t)
              : Curves.easeOut.transform(t);
          return Opacity(
            opacity: fade,
            child: Transform.translate(
              offset: Offset(0, 24 * (1 - spring)),
              child: Transform.scale(scale: 0.84 + 0.16 * spring, child: child),
            ),
          );
        },
      );
    },
  );
}

/// Q 弹居中弹窗面板：品牌头 / 标题 / 副标题 / 分隔 / 菜单项 / 脚注。
///
/// 宽度上限 [maxWidth]（默认 360），窄屏自动收缩到屏宽减两侧 24dp；
/// 高度随内容，超高时由 showSpringModal 的滚动容器兜底。
class SpringModalPanel extends StatefulWidget {
  const SpringModalPanel({
    super.key,
    this.header,
    this.title,
    this.subtitle,
    this.divider,
    this.items = const <Widget>[],
    this.footer,
    this.itemSpacing = AppSpacing.sm,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.lg,
      AppSpacing.lg,
      AppSpacing.lg - 2,
    ),
    this.maxWidth = 360,
    this.radius = 28,
    this.surfaceColor,
    this.showCloseButton = true,
    this.closeTooltip = '关闭',
    this.enterDuration = const Duration(milliseconds: 620),
  });

  /// 品牌头 / 自绘 hero（可选）。
  final Widget? header;

  /// 弹窗标题（居中、titleLarge w800）。
  final String? title;

  /// 弹窗副标题（居中、bodySmall onSurfaceVariant）。
  final String? subtitle;

  /// 标题与菜单项之间的装饰分隔（可选）。
  final Widget? divider;

  /// 菜单项（通常为 [SpringModalItem]）。
  final List<Widget> items;

  /// 弹窗脚注（可选，居中）。
  final Widget? footer;

  /// 菜单项之间的间距；分隔之后的第一项用 AppSpacing.md。
  final double itemSpacing;

  /// 弹窗内边距。
  final EdgeInsetsGeometry padding;

  /// 弹窗宽度上限。
  final double maxWidth;

  /// 弹窗圆角。
  final double radius;

  /// 弹窗底色；null = colorScheme.surface。
  final Color? surfaceColor;

  /// 右上角关闭按钮；默认显示。
  final bool showCloseButton;

  /// 关闭按钮 tooltip。
  final String closeTooltip;

  /// 内容错峰入场总时长。
  final Duration enterDuration;

  @override
  State<SpringModalPanel> createState() => _SpringModalPanelState();
}

class _SpringModalPanelState extends State<SpringModalPanel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.enterDuration,
  );

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(widget.radius);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxWidth),
      child: Container(
        decoration: BoxDecoration(
          color: widget.surfaceColor ?? cs.surface,
          borderRadius: radius,
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55)),
          boxShadow: [
            BoxShadow(
              color: cs.shadow.withValues(alpha: 0.20),
              blurRadius: 40,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                Padding(padding: widget.padding, child: _buildContent()),
                if (widget.showCloseButton)
                  Positioned(
                    top: AppSpacing.xxs,
                    right: AppSpacing.xxs,
                    child: IconButton(
                      key: kSpringModalCloseKey,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.close_rounded, size: 18),
                      color: cs.onSurfaceVariant,
                      tooltip: widget.closeTooltip,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent() {
    final entries = <_ModalEntry>[
      if (widget.header != null) _ModalEntry(widget.header!, 0),
      if (widget.title != null || widget.subtitle != null)
        _ModalEntry(
          _TitleBlock(title: widget.title, subtitle: widget.subtitle),
          AppSpacing.md,
        ),
      if (widget.divider != null) _ModalEntry(widget.divider!, AppSpacing.sm),
      for (var i = 0; i < widget.items.length; i++)
        _ModalEntry(
          widget.items[i],
          i == 0
              ? (widget.divider == null ? AppSpacing.sm : AppSpacing.md)
              : widget.itemSpacing,
        ),
      if (widget.footer != null) _ModalEntry(widget.footer!, AppSpacing.md),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < entries.length; i++) ...[
          if (i > 0) SizedBox(height: entries[i].gapBefore),
          _StaggeredEntry(
            index: i,
            controller: _controller,
            child: entries[i].widget,
          ),
        ],
      ],
    );
  }
}

class _ModalEntry {
  const _ModalEntry(this.widget, this.gapBefore);

  final Widget widget;
  final double gapBefore;
}

class _TitleBlock extends StatelessWidget {
  const _TitleBlock({this.title, this.subtitle});

  final String? title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null)
          Text(
            title!,
            textAlign: TextAlign.center,
            style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
          ),
        if (title != null && subtitle != null)
          const SizedBox(height: AppSpacing.xxs),
        if (subtitle != null)
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
      ],
    );
  }
}

/// 单个子项的错峰入场：55ms 间隔，easeOutBack 缩放 + 上浮。
class _StaggeredEntry extends StatelessWidget {
  const _StaggeredEntry({
    required this.index,
    required this.controller,
    required this.child,
  });

  final int index;
  final Animation<double> controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final start = (0.10 + index * 0.055).clamp(0.0, 0.55);
    final end = (start + 0.34).clamp(0.0, 1.0);
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) {
        final raw = ((controller.value - start) / (end - start)).clamp(
          0.0,
          1.0,
        );
        final eased = Curves.easeOutBack.transform(raw);
        return Opacity(
          opacity: Curves.easeOut.transform(raw),
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - eased)),
            child: Transform.scale(scale: 0.96 + 0.04 * eased, child: child),
          ),
        );
      },
    );
  }
}

/// 通用 Q 弹菜单行：leading / 标题 / 小标 / 副标题 / trailing。
///
/// 按下缩小到 0.97，松手 easeOutBack 回弹；底色 = 父级面板表面色，强调只由
/// outlineVariant 描边承担（边框强调不叠 accent 浅底）。
class SpringModalItem extends StatefulWidget {
  const SpringModalItem({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.badge,
    this.trailing,
    this.onTap,
  });

  final String title;
  final String? subtitle;

  /// 左侧图形槽（通常用 IgnorePointer 包住自带手势的品牌图形）。
  final Widget? leading;

  /// 标题右侧的小标（如「彩蛋」）。
  final Widget? badge;

  /// 右侧尾部；默认 chevron。
  final Widget? trailing;

  final VoidCallback? onTap;

  @override
  State<SpringModalItem> createState() => _SpringModalItemState();
}

class _SpringModalItemState extends State<SpringModalItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AnimatedScale(
      scale: _pressed ? 0.97 : 1.0,
      duration: Duration(milliseconds: _pressed ? 110 : 320),
      curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
      child: Material(
        // 底 = 父级面板表面色；强调只由描边承担。
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          side: BorderSide(color: cs.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          onHighlightChanged: (pressed) {
            if (_pressed == pressed) return;
            setState(() => _pressed = pressed);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.xs,
              AppSpacing.sm,
            ),
            child: Row(
              children: [
                if (widget.leading != null) ...[
                  widget.leading!,
                  const SizedBox(width: AppSpacing.sm),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (widget.badge != null) ...[
                            const SizedBox(width: AppSpacing.xs),
                            widget.badge!,
                          ],
                        ],
                      ),
                      if (widget.subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                widget.trailing ??
                    Icon(
                      Icons.chevron_right_rounded,
                      color: cs.onSurfaceVariant,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

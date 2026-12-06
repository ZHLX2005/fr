// Layer 4: Q 弹菜单浮卡 —— 在 BaseSheetScaffold 之上的入场 / 按压弹簧。
//
// 三段动效（全部只跑 transform / opacity，不重建子树）：
//   1. 整卡入场：0.97 → 1.00 缩放 + 14dp 上浮，easeOutBack 过冲 ~10%；
//   2. 子项错峰：品牌头 / 标题 / 分隔 / 菜单项 / 脚注按 55ms 间隔依次入场，
//      子项自身再做 0.96 → 1.00 缩放与 14dp 上浮；
//   3. 菜单行按压：按下 0.97、松手 easeOutBack 回弹。
//
// 路由用 showSpringSheet：复用全局底部弹层骨架，只把进出时长拉长到 420ms，
// 让面板弹簧在路由滑入后还有收尾空间。MediaQuery.disableAnimations 时直接
// 落到终态，不做动效。

import 'package:flutter/material.dart';

import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';
import 'base_sheet.dart';

/// 打开 Q 弹菜单浮卡（底部弹层 + 面板弹簧）。
Future<T?> showSpringSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double barrierAlpha = 0.28,
  bool isDismissible = true,
}) {
  return showBaseSheet<T>(
    context: context,
    builder: builder,
    barrierAlpha: barrierAlpha,
    isDismissible: isDismissible,
    animationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 420),
      reverseDuration: Duration(milliseconds: 260),
    ),
  );
}

/// Q 弹菜单面板：品牌头 / 标题 / 副标题 / 分隔 / 菜单项 / 脚注。
///
/// 面板高度随内容自适应（BaseSheetScaffold.shrinkToContent），适合菜单类
/// 短内容；需要滚动内容时把长列表放进 [items] 并在业务侧自行约束高度。
class SpringSheetPanel extends StatefulWidget {
  const SpringSheetPanel({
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
      AppSpacing.xs,
      AppSpacing.lg,
      AppSpacing.lg,
    ),
    this.radius,
    this.surfaceColor,
    this.borderColor,
    this.enterDuration = const Duration(milliseconds: 620),
  });

  /// 品牌头 / 自绘 hero（可选）。
  final Widget? header;

  /// 面板标题（居中、titleLarge w800）。
  final String? title;

  /// 面板副标题（居中、bodySmall onSurfaceVariant）。
  final String? subtitle;

  /// 标题与菜单项之间的装饰分隔（可选）。
  final Widget? divider;

  /// 菜单项（通常为 [SpringSheetItem]）。
  final List<Widget> items;

  /// 面板脚注（可选，居中）。
  final Widget? footer;

  /// 菜单项之间的间距；分隔之后的第一项用 AppSpacing.md。
  final double itemSpacing;

  /// 面板内边距。
  final EdgeInsetsGeometry padding;

  /// 面板圆角；null = BaseSheetScaffold 浮卡默认 28。
  final double? radius;

  /// 面板底色；null = colorScheme.surface。
  final Color? surfaceColor;

  /// 面板描边；null = 不描边。
  final Color? borderColor;

  /// 面板入场弹簧时长。
  final Duration enterDuration;

  @override
  State<SpringSheetPanel> createState() => _SpringSheetPanelState();
}

class _SpringSheetPanelState extends State<SpringSheetPanel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.enterDuration,
  );

  late final CurvedAnimation _enter = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.0, 0.82, curve: Curves.easeOutBack),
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
    _enter.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _enter,
      // child 只构建一次：每个 tick 只套 Transform，不重建面板子树。
      child: BaseSheetScaffold(
        shrinkToContent: true,
        radius: widget.radius,
        surfaceColor: widget.surfaceColor ?? cs.surface,
        borderColor: widget.borderColor,
        child: Padding(padding: widget.padding, child: _buildContent()),
      ),
      builder: (context, child) {
        final t = _enter.value;
        return Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: Transform.scale(
            scale: 0.97 + 0.03 * t,
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        );
      },
    );
  }

  Widget _buildContent() {
    final entries = <_PanelEntry>[
      if (widget.header != null) _PanelEntry(widget.header!, 0),
      if (widget.title != null || widget.subtitle != null)
        _PanelEntry(
          _TitleBlock(title: widget.title, subtitle: widget.subtitle),
          AppSpacing.md,
        ),
      if (widget.divider != null) _PanelEntry(widget.divider!, AppSpacing.sm),
      for (var i = 0; i < widget.items.length; i++)
        _PanelEntry(
          widget.items[i],
          i == 0
              ? (widget.divider == null ? AppSpacing.sm : AppSpacing.md)
              : widget.itemSpacing,
        ),
      if (widget.footer != null) _PanelEntry(widget.footer!, AppSpacing.md),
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

class _PanelEntry {
  const _PanelEntry(this.widget, this.gapBefore);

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
class SpringSheetItem extends StatefulWidget {
  const SpringSheetItem({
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
  State<SpringSheetItem> createState() => _SpringSheetItemState();
}

class _SpringSheetItemState extends State<SpringSheetItem> {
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

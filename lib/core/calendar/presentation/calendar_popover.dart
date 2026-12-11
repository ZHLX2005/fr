// 日历域内「悬浮卡片菜单」（iOS 弹出式菜单）。
//
// 需求（#32）：点击按钮 → 出现一个对应的卡片悬浮功能列表，带弹簧缓冲的
// 弹出动效，iOS 的操作逻辑；不再为这类一次性动作开底部抽屉。
//
// 形态：透明遮罩（点遮罩即关）+ 贴锚点弹出的毛玻璃卡
// （ClipRRect → BackdropFilter 模糊 → 半透明 surface + 发丝边 + 柔和投影）。
// 行间 hairline 分隔，破坏性动作（删除）只把文字与图标染成 danger，不垫色块。
//
// 动效：从锚点所在的角 scale 0.6 → 1（easeOutBack 过冲后回落）+ 淡入，
// 退场 easeIn 快速收拢；全程只跑 transform / opacity。
// MediaQuery.disableAnimations 时直接落到终态。
//
// 只服务日历一个域，按《Eb01 组件能力目录》§4 留在模块内，不下沉 global。

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design_tokens/radius.dart';
import '../../../design_tokens/spacing.dart';
import 'calendar_controls.dart';
import 'calendar_palette.dart';

/// 菜单行。
///
/// 两种形态：
///   · 动作行（默认）：点整行 → 关菜单后执行 [onTap]；
///   · 开关行（给了 [switchValue] + [onSwitchChanged]）：只有右侧开关可点，
///     切换即时生效、不关菜单。
class CalendarPopoverItem {
  const CalendarPopoverItem({
    required this.icon,
    required this.label,
    this.onTap,
    this.destructive = false,
    this.switchValue,
    this.onSwitchChanged,
  });

  final IconData icon;
  final String label;

  /// 动作行点击后的回调（在菜单关闭之后执行）。
  final VoidCallback? onTap;

  /// 破坏性动作（删除）：文字与图标用 danger，不垫底色。
  final bool destructive;

  final bool? switchValue;
  final ValueChanged<bool>? onSwitchChanged;

  bool get isSwitch => switchValue != null && onSwitchChanged != null;
}

/// 在 [anchorContext] 指向的按钮旁弹出悬浮卡片菜单。
///
/// [width] 是卡片宽度上限（窄屏自动收缩到屏宽减两侧留白）。默认 264：
/// 「图标 + 最长文案（8 个汉字）+ 开关」一行放得下，不会被省略号截断。
/// 菜单贴锚点下方 / 上方（看锚点在屏幕上半还是下半）、右对齐或左对齐
/// （看锚点在右半还是左半），并夹在屏内留边距。
Future<void> showCalendarPopover({
  required BuildContext context,
  required BuildContext anchorContext,
  required List<CalendarPopoverItem> items,
  double width = 264,
}) {
  final anchorBox = anchorContext.findRenderObject();
  final overlay = Overlay.of(context);
  final overlayBox = overlay.context.findRenderObject();
  if (anchorBox is! RenderBox ||
      !anchorBox.hasSize ||
      overlayBox is! RenderBox ||
      !overlayBox.hasSize) {
    return Future<void>.value();
  }
  final anchor =
      anchorBox.localToGlobal(Offset.zero, ancestor: overlayBox) & anchorBox.size;
  final preferAbove = anchor.center.dy > overlayBox.size.height / 2;
  final alignRight = anchor.center.dx > overlayBox.size.width / 2;
  final reduceMotion = MediaQuery.disableAnimationsOf(context);

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    // iOS 弹出菜单不压暗背景：遮罩只负责「点外面关闭」。
    barrierColor: Colors.transparent,
    transitionDuration: reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 240),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      final palette = CalendarPalette.of(dialogContext);
      return CustomSingleChildLayout(
        delegate: _PopoverLayout(
          anchor: anchor,
          preferAbove: preferAbove,
          alignRight: alignRight,
          width: width,
        ),
        child: _PopoverCard(palette: palette, items: items),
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
              : Curves.easeOut.transform((t / 0.6).clamp(0.0, 1.0));
          return Opacity(
            opacity: fade.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: 0.6 + 0.4 * spring,
              alignment: Alignment(
                alignRight ? 1 : -1,
                preferAbove ? 1 : -1,
              ),
              child: child,
            ),
          );
        },
      );
    },
  );
}

/// 卡片定位：贴锚点、空间不够翻面、夹在屏内。
class _PopoverLayout extends SingleChildLayoutDelegate {
  const _PopoverLayout({
    required this.anchor,
    required this.preferAbove,
    required this.alignRight,
    required this.width,
  });

  final Rect anchor;
  final bool preferAbove;
  final bool alignRight;
  final double width;

  static const double _gap = AppSpacing.xs;
  static const double _margin = AppSpacing.sm;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      maxWidth: math.max(
        0.0,
        math.min(width, constraints.maxWidth - _margin * 2),
      ),
      maxHeight: math.max(0.0, constraints.maxHeight - _margin * 2),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxLeft = size.width - _margin - childSize.width;
    final maxTop = size.height - _margin - childSize.height;
    final below = anchor.bottom + _gap;
    final above = anchor.top - _gap - childSize.height;
    var top = preferAbove ? above : below;
    // 首选侧放不下就翻到另一侧。
    if (!preferAbove && top > maxTop) top = above;
    if (preferAbove && top < _margin) top = below;
    final left = alignRight ? anchor.right - childSize.width : anchor.left;
    return Offset(
      left.clamp(_margin, math.max(_margin, maxLeft)),
      top.clamp(_margin, math.max(_margin, maxTop)),
    );
  }

  @override
  bool shouldRelayout(covariant _PopoverLayout oldDelegate) =>
      oldDelegate.anchor != anchor ||
      oldDelegate.preferAbove != preferAbove ||
      oldDelegate.alignRight != alignRight ||
      oldDelegate.width != width;
}

/// 毛玻璃卡片本体：投影 → 裁剪 → 模糊 → 半透明底 + 发丝边 → 菜单行。
class _PopoverCard extends StatefulWidget {
  const _PopoverCard({required this.palette, required this.items});

  final CalendarPalette palette;
  final List<CalendarPopoverItem> items;

  @override
  State<_PopoverCard> createState() => _PopoverCardState();
}

class _PopoverCardState extends State<_PopoverCard> {
  /// 开关行的本地值：切换后立刻反映在 UI 上，再由回调落库。
  late List<bool> _switchValues;

  @override
  void initState() {
    super.initState();
    _switchValues = [
      for (final item in widget.items) item.switchValue ?? false,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final radius = BorderRadius.circular(AppRadius.xl);
    return Container(
      // 投影画在裁剪外层，避免被 ClipRRect 裁掉。
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: p.shadow,
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            decoration: BoxDecoration(
              color: p.background.withValues(alpha: 0.78),
              borderRadius: radius,
              border: Border.all(
                color: p.divider.withValues(alpha: 0.6),
                width: 0.6,
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < widget.items.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 0.6,
                        thickness: 0.6,
                        color: p.divider.withValues(alpha: 0.6),
                      ),
                    _PopoverRow(
                      palette: p,
                      item: widget.items[i],
                      switchValue: _switchValues[i],
                      onSwitchChanged: (value) {
                        setState(() => _switchValues[i] = value);
                        widget.items[i].onSwitchChanged?.call(value);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PopoverRow extends StatefulWidget {
  const _PopoverRow({
    required this.palette,
    required this.item,
    required this.switchValue,
    required this.onSwitchChanged,
  });

  final CalendarPalette palette;
  final CalendarPopoverItem item;
  final bool switchValue;
  final ValueChanged<bool> onSwitchChanged;

  @override
  State<_PopoverRow> createState() => _PopoverRowState();
}

class _PopoverRowState extends State<_PopoverRow> {
  bool _pressed = false;

  void _fire() {
    HapticFeedback.selectionClick();
    // 先关菜单再执行动作：动作里要弹确认 / 表单时，菜单已经让位。
    Navigator.of(context).pop();
    widget.item.onTap?.call();
  }

  void _toggleSwitch() {
    HapticFeedback.selectionClick();
    widget.onSwitchChanged(!widget.switchValue);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final item = widget.item;
    final color = item.destructive ? p.danger : p.textPrimary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // 整行可点：开关行点文字也切换（只有关关可点的话，点行像没反应）。
      // 开关行切换后菜单不关（iOS 弹出菜单的开关也是就地生效）。
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: item.isSwitch ? _toggleSwitch : _fire,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        // 按压高亮只在按下那一下出现，不是常驻色块。
        color: _pressed ? p.divider.withValues(alpha: 0.28) : Colors.transparent,
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: Row(
          children: [
            Icon(item.icon, size: 20, color: color),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w400,
                  color: color,
                ),
              ),
            ),
            if (item.isSwitch) ...[
              const SizedBox(width: AppSpacing.sm),
              // 开关自己的点击被父行的 onTap 接管（父行 opaque），
              // 这里只负责画。
              IgnorePointer(
                child: CalendarSwitch(
                  value: widget.switchValue,
                  palette: p,
                  onChanged: widget.onSwitchChanged,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

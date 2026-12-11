// iOS 小圆钮：抽屉头部的 ✕ / ✓，以及左上角的圆形返回钮。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../button/main.dart';

/// 左上角圆形返回钮的标准规格：32 高玻璃圆钮 + 18 图标。
///
/// 与紧凑导航里的顶部操作钮同颗大小（`kCompactNavControlSize` 即取此值），
/// 整行控件因此同一规格。
const double kIosBackButtonSize = 32;
const double kIosBackButtonIconSize = 18;

/// 圆钮配色。
enum IosCircleButtonVariant {
  /// 中性：发丝描边 + 极淡的中性底，图标用 onSurface（抽屉左上角的 ✕）。
  neutral,

  /// 强调：accent 实心底 + onPrimary 图标（抽屉右上角的 ✓）。
  accent,
}

/// iOS 风格小圆钮：圆形、按压轻微回缩、自带触感。
///
/// [onTap] 为 null 时呈禁用态（底色与图标一起变淡），不响应点击。
/// 颜色全部取自 [ColorScheme]，随 7 套主题走。
class IosCircleButton extends StatefulWidget {
  const IosCircleButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.variant = IosCircleButtonVariant.neutral,
    this.size = 44,
    this.iconSize = 20,
    this.tooltip,
  });

  final IconData icon;

  /// 点击回调；null = 禁用。
  final VoidCallback? onTap;

  final IosCircleButtonVariant variant;
  final double size;
  final double iconSize;

  /// 无障碍提示；非 null 时包一层 [Tooltip]。
  final String? tooltip;

  @override
  State<IosCircleButton> createState() => _IosCircleButtonState();
}

class _IosCircleButtonState extends State<IosCircleButton> {
  bool _pressed = false;

  void _fire() {
    HapticFeedback.lightImpact();
    widget.onTap!.call();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.onTap != null;
    final accent = widget.variant == IosCircleButtonVariant.accent;
    final background = !enabled
        ? cs.onSurface.withValues(alpha: 0.10)
        : accent
        ? cs.primary
        : cs.onSurface.withValues(alpha: 0.06);
    final foreground = !enabled
        ? cs.onSurface.withValues(alpha: 0.35)
        : accent
        ? cs.onPrimary
        : cs.onSurface;

    final button = Semantics(
      button: true,
      enabled: enabled,
      label: widget.tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTap: enabled ? _fire : null,
        child: AnimatedScale(
          scale: _pressed ? 0.92 : 1,
          duration: const Duration(milliseconds: 110),
          child: Container(
            width: widget.size,
            height: widget.size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: background,
              shape: BoxShape.circle,
              border: accent ? null : Border.all(color: cs.outline),
            ),
            child: Icon(widget.icon, size: widget.iconSize, color: foreground),
          ),
        ),
      ),
    );
    if (widget.tooltip == null) return button;
    return Tooltip(message: widget.tooltip!, child: button);
  }
}

/// 左上角的圆形返回钮：玻璃圆钮里一颗返回箭头，而不是裸箭头。
///
/// 规格取自远程操作页共享头部（32 高玻璃圆钮 + 18 图标）；玻璃底由原子件
/// `BaseIconButton.glass` 提供，这里只把「返回」这件事标准化成一个名字。
class IosBackButton extends StatelessWidget {
  const IosBackButton({
    super.key,
    required this.onTap,
    this.tooltip = '返回',
    this.size = kIosBackButtonSize,
    this.iconSize = kIosBackButtonIconSize,
  });

  final VoidCallback onTap;
  final String? tooltip;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return BaseIconButton(
      icon: Icons.arrow_back_ios_new,
      tooltip: tooltip,
      onTap: onTap,
      variant: BaseIconButtonVariant.glass,
      size: size,
      iconSize: iconSize,
    );
  }
}

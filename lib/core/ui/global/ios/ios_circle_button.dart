// iOS 小圆钮：抽屉头部的 ✕ / ✓，以及左上角的圆形返回钮。
//
// 材质（2026-12 扁平线条感）：两颗钮都走扁平描边风格——纯色底 + 一圈浅
// 细线，不做竖向渐变、不投影、不画高光；按下只回缩并轻微染一层底色。颜色
// 全部从 ColorScheme 派生（7 套主题成立），不使用 BackdropFilter：头部背后
// 没有内容，模糊只会每帧多一次离屏合成，而输入法唤醒时最贵的就是重绘。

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
  /// 中性：浅细线描边 + 中性图标（抽屉左上角的 ✕）。
  neutral,

  /// 强调：主题色细线描边 + 主题色图标（抽屉右上角的 ✓）。
  accent,
}

/// iOS 风格小圆钮：扁平圆、浅线描边、按压轻微回缩、自带触感。
///
/// [onTap] 为 null 时呈禁用态（描边与图标一起变淡），不响应点击。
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

    // 扁平线条感：底色只做 surface 底 + 按下时一层极淡的主题/中性染色；
    // 描边是唯一的形状语言（浅细线），无渐变、无投影、无高光。
    final tint = accent ? cs.primary : cs.onSurface;
    final Color base;
    if (!enabled) {
      base = cs.surface;
    } else if (_pressed) {
      base = Color.alphaBlend(tint.withValues(alpha: 0.10), cs.surface);
    } else {
      base = cs.surface;
    }

    final Color borderColor;
    final Color iconColor;
    if (!enabled) {
      borderColor = cs.outline.withValues(alpha: 0.22);
      iconColor = tint.withValues(alpha: 0.32);
    } else if (accent) {
      borderColor = cs.primary.withValues(alpha: 0.55);
      iconColor = cs.primary;
    } else {
      borderColor = cs.outline.withValues(alpha: 0.45);
      iconColor = cs.onSurface;
    }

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
              shape: BoxShape.circle,
              color: base,
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Icon(widget.icon, size: widget.iconSize, color: iconColor),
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

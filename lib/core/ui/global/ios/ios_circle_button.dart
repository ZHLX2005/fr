// iOS 小圆钮：抽屉头部的 ✕ / ✓，以及左上角的圆形返回钮。
//
// 材质（2026-12）：两颗钮都要有「材质感」而不是塑胶饼——竖向渐变（顶亮底暗）
// + 顶部一道发丝高光 + 柔和外投影，按下时回缩并加深。全部从 ColorScheme
// 派生（7 套主题成立），不使用 BackdropFilter：头部背后没有内容，模糊只会
// 每帧多一次离屏合成，而输入法唤醒时最贵的就是重绘。

import 'dart:math' as math;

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
    this.shadow = true,
  });

  final IconData icon;

  /// 点击回调；null = 禁用。
  final VoidCallback? onTap;

  final IosCircleButtonVariant variant;
  final double size;
  final double iconSize;

  /// 无障碍提示；非 null 时包一层 [Tooltip]。
  final String? tooltip;

  /// 是否带柔和外投影；false = 平贴（面板要求「按钮不要阴影」时用）。
  final bool shadow;

  @override
  State<IosCircleButton> createState() => _IosCircleButtonState();
}

class _IosCircleButtonState extends State<IosCircleButton> {
  bool _pressed = false;

  void _fire() {
    HapticFeedback.lightImpact();
    widget.onTap!.call();
  }

  /// 按亮度微调明度（HSL 相对位移，7 套主题都成立）。
  static Color _shiftLightness(Color color, double delta) {
    final hsl = HSLColor.fromColor(color);
    return hsl
        .withLightness((hsl.lightness + delta).clamp(0.0, 1.0))
        .toColor();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.onTap != null;
    final accent = widget.variant == IosCircleButtonVariant.accent;
    final isDark = cs.brightness == Brightness.dark;

    // 底色：中性 = surface 掺一档 onSurface（不做纯灰饼）；强调 = primary。
    // 禁用态一律向 surface 回退——中性取启用态掺色的一半，强调改成淡淡一层
    // primary 染色。这样「底色与图标一起变淡」在 7 套主题下都成立；不能沿用
    // 旧版「禁用 alpha 更大」的写法（浅色反而更深、深色与启用态完全相同）。
    final Color base;
    if (!enabled) {
      base = Color.alphaBlend(
        (accent ? cs.primary : cs.onSurface).withValues(
          alpha: accent ? 0.12 : (isDark ? 0.05 : 0.035),
        ),
        cs.surface,
      );
    } else if (accent) {
      base = cs.primary;
    } else {
      base = Color.alphaBlend(
        cs.onSurface.withValues(alpha: isDark ? 0.10 : 0.07),
        cs.surface,
      );
    }

    // 竖向渐变：顶部提亮、底部压暗；按下再整体加深一档。
    final pressDepth = _pressed ? 0.035 : 0.0;
    final top = _shiftLightness(base, (isDark ? 0.055 : 0.030) - pressDepth);
    final bottom = _shiftLightness(base, (isDark ? -0.020 : -0.050) - pressDepth);

    final foreground = !enabled
        ? cs.onSurface.withValues(alpha: 0.35)
        : accent
        ? cs.onPrimary
        : cs.onSurface;

    // 发丝高光：亮色主题近白、暗色主题取 onSurface（都是 ColorScheme 角色）。
    final highlightBase = isDark ? cs.onSurface : cs.surface;
    final highlight = highlightBase.withValues(
      alpha: !enabled
          ? 0.18
          : (_pressed ? 0.32 : (accent ? 0.62 : 0.50)),
    );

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
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [top, bottom],
              ),
              // 中性保留发丝描边；强调靠渐变与高光收边，不描边。
              border: accent ? null : Border.all(color: cs.outline),
              // 柔和外投影：强调钮略实一点，让它在头部「浮」起来。
              // [shadow] 为 false 时不投影（面板要求「按钮不要阴影」）。
              boxShadow: widget.shadow
                  ? [
                      BoxShadow(
                        color: cs.shadow.withValues(
                          alpha: !enabled ? 0.10 : (accent ? 0.22 : 0.16),
                        ),
                        blurRadius: accent ? 12 : 10,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: Stack(
              alignment: Alignment.center,
              // 铺满整颗钮：否则 Stack 会缩到图标大小（20），高光弧就画在中间
              // 的小方框里，而不是沿圆周走。
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: CustomPaint(
                    painter: _TopSpecularPainter(
                      color: highlight,
                      inset: widget.size * 0.04,
                    ),
                  ),
                ),
                Center(
                  child: Icon(
                    widget.icon,
                    size: widget.iconSize,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (widget.tooltip == null) return button;
    return Tooltip(message: widget.tooltip!, child: button);
  }
}

/// 顶部一道发丝高光：沿圆的上沿描一段 0.9dp 的弧，向下渐隐。
///
/// 用 shader 而不是 BackdropFilter——只是一次极轻量的描边，不触发离屏合成。
class _TopSpecularPainter extends CustomPainter {
  const _TopSpecularPainter({required this.color, required this.inset});

  final Color color;

  /// 描边离圆边的内缩（避免被圆裁掉一半线宽）。
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(0, 0, size.width, size.height).deflate(inset);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..strokeCap = StrokeCap.round
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color, color.withValues(alpha: 0)],
        stops: const [0.0, 0.62],
      ).createShader(rect);
    // 180° → 360°（屏幕坐标里正好经过上沿），只取上沿一段。
    canvas.drawArc(
      rect,
      math.pi * 1.10,
      math.pi * 0.80,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_TopSpecularPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.inset != inset;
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

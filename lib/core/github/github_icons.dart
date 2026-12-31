// GitHub 模块的功能图标 —— 统一走 `assets/github-icons/` 的 SVG。
//
// 为什么不用 Material Icons：同一组图标要在仓库行、提交行、Actions 行里
// 反复出现，且需要随主题色着色；SVG 单目录集中存放，换皮肤/换主题时只改
// 一处。图标本身是单色描边（#2B3445），这里用 colorFilter 按当前颜色着色，
// 不依赖 SVG 内的硬编码色值。

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/context/colors.dart';

/// 图标名（与 `assets/github-icons/{name}.svg` 对应）。
class GithubIconName {
  static const repo = 'repo';
  static const commit = 'commit';
  static const actions = 'actions';
  static const branch = 'branch';
  static const star = 'star';
  static const fork = 'fork';
  static const lock = 'lock';
  static const external = 'external';
  static const user = 'user';
  static const org = 'org';
  static const search = 'search';
  static const settings = 'settings';
  static const chevronRight = 'chevron-right';
  static const refresh = 'refresh';
  static const info = 'info';
  static const filter = 'filter';
  static const check = 'check';
  static const close = 'x';
  static const clock = 'clock';
  static const eye = 'eye';
  static const eyeOff = 'eye-off';

  GithubIconName._();
}

class GithubIcon extends StatelessWidget {
  const GithubIcon(
    this.name, {
    super.key,
    this.size = 16,
    this.color,
    this.semanticsLabel,
  });

  final String name;
  final double size;
  final Color? color;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final icon = SvgPicture.asset(
      'assets/github-icons/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(
        color ?? context.colors.textMuted,
        BlendMode.srcIn,
      ),
    );
    if (semanticsLabel == null) return icon;
    return Semantics(label: semanticsLabel, image: true, child: icon);
  }
}

/// 图标操作钮：透明底 + 鼠标悬浮时的主题色浅阴影（UI 模板要求），
/// 不用 tint 底——强调只落在图标颜色和阴影上。
class GithubIconButton extends StatefulWidget {
  const GithubIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 30,
    this.iconSize = 16,
    this.color,
  });

  final String icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final Color? color;

  @override
  State<GithubIconButton> createState() => _GithubIconButtonState();
}

class _GithubIconButtonState extends State<GithubIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = context.colors.accent;
    final enabled = widget.onPressed != null;
    final foreground = !enabled
        ? context.colors.textMuted.withValues(alpha: 0.4)
        : (_hovered ? accent : (widget.color ?? context.colors.textMuted));

    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: widget.size,
              height: widget.size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                boxShadow: _hovered && enabled
                    ? [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.18),
                          blurRadius: 10,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: GithubIcon(
                widget.icon,
                size: widget.iconSize,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

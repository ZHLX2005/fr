// GitHub 模块的共享小件 —— 只服务 `lib/core/github/`，不下沉到 global。
//
// 视觉基线（任务模板）：无渐变、无 tint 底、无卡片立体感；区块靠 1px 描边
// 表达，悬浮时给主题色浅阴影反馈。所有颜色走 `context.colors`。

import 'package:flutter/material.dart';

import '../../design_tokens/radius.dart';
import '../../design_tokens/spacing.dart';
import '../theme/context/colors.dart';
import '../ui/global/button/main.dart';
import 'github_icons.dart';

/// 线条按钮样式：透明底 + 同色 1px 描边 + 同色前景。
///
/// 不复用 `EmphasisButton.borderEmphasis`——它带 accent 派生浅底，违反
/// 《Ed01 边框强调式减负》「描边容器内外不得有色差」的红线。
ButtonStyle githubLineButtonStyle(BuildContext context, {Color? color}) {
  final c = context.colors;
  final fg = color ?? c.text;
  return OutlinedButton.styleFrom(
    foregroundColor: fg,
    backgroundColor: null,
    side: BorderSide(color: fg.withValues(alpha: 0.6), width: 1),
    minimumSize: const Size(0, 34),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.sm),
    ),
    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
  );
}

/// 描边区块：透明底 + 1px outline；悬浮/选中时描边转 accent 并加浅阴影。
class GithubOutlinePanel extends StatefulWidget {
  const GithubOutlinePanel({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(AppSpacing.sm),
    this.selected = false,
    this.margin = EdgeInsets.zero,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final bool selected;
  final EdgeInsetsGeometry margin;

  @override
  State<GithubOutlinePanel> createState() => _GithubOutlinePanelState();
}

class _GithubOutlinePanelState extends State<GithubOutlinePanel> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final active = _hovered || widget.selected;
    final panel = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      margin: widget.margin,
      padding: widget.padding,
      decoration: BoxDecoration(
        // 底透明：强调只由描边承载（E 序列红线）。
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: active ? c.accent : c.outline,
          width: active ? 1.4 : 1,
        ),
        boxShadow: _hovered
            ? [
                BoxShadow(
                  color: c.accent.withValues(alpha: 0.14),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      child: widget.child,
    );

    if (widget.onTap == null) return panel;
    return Semantics(
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: panel,
        ),
      ),
    );
  }
}

/// 线条筛选片（替代 FilledButton 的选中态）：选中 = accent 描边 + accent 文字。
class GithubFilterChip extends StatefulWidget {
  const GithubFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? icon;

  @override
  State<GithubFilterChip> createState() => _GithubFilterChipState();
}

class _GithubFilterChipState extends State<GithubFilterChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final active = widget.selected;
    final fg = active ? c.accent : c.textMuted;

    return Semantics(
      button: true,
      selected: active,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active ? c.accent : c.outline,
                width: active ? 1.4 : 1,
              ),
              boxShadow: _hovered && !active
                  ? [
                      BoxShadow(
                        color: c.accent.withValues(alpha: 0.12),
                        blurRadius: 8,
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[
                  GithubIcon(widget.icon!, size: 13, color: fg),
                  const SizedBox(width: 5),
                ],
                Text(
                  widget.label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 列表筛选输入框（线条风格）：首页仓库筛选与仓库页提交筛选共用。
class GithubSearchField extends StatelessWidget {
  const GithubSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.height = 36,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: height,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        style: Theme.of(context).textTheme.bodySmall,
        decoration: InputDecoration(
          isDense: true,
          hintText: hintText,
          hintStyle: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: c.textMuted),
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 10, right: 6),
            child: GithubIcon(
              GithubIconName.search,
              size: 15,
              color: c.textMuted,
            ),
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 30,
            minHeight: 30,
          ),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 8,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            borderSide: BorderSide(color: c.outline),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            borderSide: BorderSide(color: c.accent),
          ),
        ),
      ),
    );
  }
}

/// 小徽标（私有 / 归档 / fork）—— 1px 描边、无底色。
class GithubBadge extends StatelessWidget {
  const GithubBadge({super.key, required this.label, this.icon});

  final String label;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xs),
        border: Border.all(color: c.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            GithubIcon(icon!, size: 11, color: c.textMuted),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: c.textMuted, fontSize: 10),
          ),
        ],
      ),
    );
  }
}

/// 区块标题：小号加重弱色，右侧可挂操作。
class GithubSectionHeader extends StatelessWidget {
  const GithubSectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(
      0,
      AppSpacing.md,
      0,
      AppSpacing.xs,
    ),
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: c.textMuted,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// 分页页脚：还有下一页给「加载更多」，到底了给一行弱色说明。
///
/// [error] 非空 = 上一次「加载更多」失败：已加载的列表保持不动，页脚换成
/// 失败原因 + 重试（游标仍停在失败的那一页）。
class GithubPageFooter extends StatelessWidget {
  const GithubPageFooter({
    super.key,
    required this.hasMore,
    required this.loading,
    required this.onLoadMore,
    this.itemCount = 0,
    this.error,
  });

  final bool hasMore;
  final bool loading;
  final VoidCallback onLoadMore;
  final int itemCount;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (!hasMore && itemCount == 0 && error == null) {
      return const SizedBox.shrink();
    }
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Container(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sm,
            AppSpacing.xs,
            AppSpacing.xs,
            AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: c.outline),
          ),
          child: Row(
            children: [
              GithubIcon(GithubIconName.info, size: 14, color: c.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  error!,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: c.textMuted),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: loading ? null : onLoadMore,
                style: githubLineButtonStyle(context, color: c.textMuted),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Center(
        child: hasMore
            ? SizedBox(
                height: 36,
                child: OutlinedButton(
                  onPressed: loading ? null : onLoadMore,
                  style: githubLineButtonStyle(context, color: c.textMuted),
                  child: loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('加载更多'),
                ),
              )
            : Text(
                '已到最后一页 · 共 $itemCount 项',
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: c.textMuted),
              ),
      ),
    );
  }
}

/// 统一错误态：图标 + 消息 + 重试。
class GithubErrorView extends StatelessWidget {
  const GithubErrorView({
    super.key,
    required this.message,
    required this.onRetry,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final VoidCallback onRetry;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GithubIcon(GithubIconName.info, size: 40, color: c.textMuted),
            const SizedBox(height: AppSpacing.sm),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.xs,
              children: [
                BaseButton(label: '重试', onPressed: onRetry),
                if (actionLabel != null && onAction != null)
                  BaseButton(
                    label: actionLabel!,
                    onPressed: onAction,
                    foreground: c.accent,
                    border: c.accent,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 首屏加载态。
class GithubLoadingView extends StatelessWidget {
  const GithubLoadingView({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          if (label != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              label!,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: context.colors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

/// 空态：一行弱色图标 + 文案，不占满屏。
class GithubEmptyView extends StatelessWidget {
  const GithubEmptyView({super.key, required this.icon, required this.message});

  final String icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GithubIcon(icon, size: 34, color: c.outline),
          const SizedBox(height: AppSpacing.xs),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

// iOS 设置分组卡：「抽屉正文都是设置」用的三件——卡、行、展开行。

import 'package:flutter/material.dart';

import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';

/// 设置分组卡：比卡面略深一档的圆角容器，行与行之间自动插发丝分隔线。
///
/// [children] 直接放行（[IosSettingsRow] / [IosDisclosureRow] / 自排版内容），
/// 不需要自己插分隔线；整卡需要内边距时传 [padding]（标题输入这类裸内容用）。
class IosSettingsCard extends StatelessWidget {
  const IosSettingsCard({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const IosSettingsDivider(),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// 卡内发丝分隔线（贯穿卡宽）。
class IosSettingsDivider extends StatelessWidget {
  const IosSettingsDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 0.6,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}

/// 设置行：左（图标 + 文案）右（控件）的标准一行。
///
/// [onTap] 非 null 时整行可点；给了 [trailing] 且没有 [onTap] 时只有控件可点。
class IosSettingsRow extends StatelessWidget {
  const IosSettingsRow({
    super.key,
    required this.label,
    this.icon,
    this.trailing,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final iconWidget = icon;
    final trailingWidget = trailing;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 46),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: Row(
          children: [
            if (iconWidget != null) ...[
              Icon(iconWidget, size: 20, color: cs.onSurfaceVariant),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontSize: 15,
                  color: cs.onSurface,
                ),
              ),
            ),
            if (trailingWidget != null) trailingWidget,
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: row,
    );
  }
}

/// 展开行：居中的「更多设置 ⌄」，点一下展开 / 收起它下面的行。
class IosDisclosureRow extends StatelessWidget {
  const IosDisclosureRow({
    super.key,
    required this.label,
    required this.expanded,
    required this.onTap,
  });

  final String label;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: 15,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(width: AppSpacing.xxs),
            AnimatedRotation(
              turns: expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 180),
              child: Icon(
                Icons.expand_more,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

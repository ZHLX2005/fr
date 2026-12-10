// 空白画布：新原型的起点。
//
// 这里只演示「一个全屏页面 + 主题色板 + 假卡片」的最小结构；
// 复制整个 prototypes/blank_canvas/ 目录改名即可开始新原型。

import 'package:flutter/material.dart';

import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';

class BlankCanvasPage extends StatelessWidget {
  const BlankCanvasPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.xxl,
        ),
        children: [
          Text(
            '空白画布',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '复制 lib/dev/ui_lab/prototypes/blank_canvas/ 为新目录，'
            '换成你的页面，再在 ui_lab_prototype.dart 注册一行。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          _ColorTokens(scheme: scheme),
          const SizedBox(height: AppSpacing.lg),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadius.xl),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '示例卡片',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '这里放你的原型内容。建议先用假数据把信息密度、层级和'
                  '空态 / 加载态 / 错误态都摆出来，再接真实业务。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    FilledButton(
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('假动作，不会提交')),
                        );
                      },
                      child: const Text('主按钮'),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    OutlinedButton(
                      onPressed: () {},
                      child: const Text('次按钮'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ColorTokens extends StatelessWidget {
  const _ColorTokens({required this.scheme});

  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = <String, Color>{
      'primary': scheme.primary,
      'secondary': scheme.secondary,
      'tertiary': scheme.tertiary,
      'surfaceContainer': scheme.surfaceContainerHighest,
      'onSurfaceVariant': scheme.onSurfaceVariant,
      'error': scheme.error,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '主题色板（跟随 UI Lab 右上角切换）',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            for (final entry in tokens.entries)
              Container(
                width: 96,
                padding: const EdgeInsets.all(AppSpacing.xs),
                decoration: BoxDecoration(
                  color: entry.value,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Text(
                  entry.key,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: _readableOn(entry.value),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Color _readableOn(Color color) {
    // 色板标签是调试信息，需要压在任意色块上；按亮度选黑白是唯一稳妥的做法。
    // 这里不引入主题色，避免标签在同类色上消失。
    return color.computeLuminance() > 0.5 ? Colors.black87 : Colors.white;
  }
}
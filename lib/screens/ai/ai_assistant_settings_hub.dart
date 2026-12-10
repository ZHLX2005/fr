// AI 助手设置页 —— 通用 AI 配置（Agent / Format 共用）。
//
// 原为「通用 AI / pi」双 Tab 聚合页；pi 模块（使用率过低）已下线，
// 只剩一份通用 AI 配置，所以不再需要 Tab，直接复用既有设置页的内嵌模式
// （embedded: true 只交出滚动主体，不带各自的 Scaffold/AppBar）。
//
// 两种形态：
// - [embedded] = false：独立路由（自带 AppBar + 灰底画布）；
// - [embedded] = true ：作为 AI 外壳正文主卡的一页（顶栏由外壳提供，
//   这里补一层灰底画布，白卡才有层次）。

import 'package:flutter/material.dart';

import '../../core/ai_chat/ai_chat_settings_page.dart';
import '../../design_tokens/spacing.dart';

/// AI 助手设置页：一份通用 AI 配置（Agent / Format 共用）。
class AiAssistantSettingsHub extends StatelessWidget {
  const AiAssistantSettingsHub({super.key, this.embedded = false});

  /// true = 只交出设置主体，供外壳正文主卡内嵌。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = _HubPane(
      hint: 'Agent、Format 共用此配置',
      child: const AIChatSettingsPage(embedded: true),
    );

    if (embedded) {
      // 设置页画布配方是灰底 + 卡面 surface；内嵌到正文主卡（surface）时
      // 自己补一层灰底，否则白卡贴在白底上会失去层次。
      return ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: body,
      );
    }

    return Scaffold(
      // 灰底画布：对齐 SettingsPageScaffold 家族配方（明度分层，无投影）。
      backgroundColor: scheme.surfaceContainerHighest,
      appBar: AppBar(title: const Text('助手设置')),
      body: body,
    );
  }
}

/// 设置主体容器：顶部一句归属提示 + 设置内容。
class _HubPane extends StatelessWidget {
  final String hint;
  final Widget child;

  const _HubPane({required this.hint, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            0,
          ),
          child: Text(
            hint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

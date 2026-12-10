// AI 助手设置聚合页 —— 多应用设置入口（第 2 轮反馈：侧边栏「设置」应该是
// 几个应用的设置，用 Tab 之类切换）。
//
// 结构：顶部 Tab（通用 AI / pi）+ 各自的设置主体。
// 两个 Tab 复用既有设置页的内嵌模式（embedded: true 只交出滚动主体，
// 不带各自的 Scaffold/AppBar），保存动作仍在各自表单内，不重复实现。
//
// 两种形态：
// - [embedded] = false：独立路由（自带 AppBar + 灰底画布）；
// - [embedded] = true ：作为 AI 外壳正文主卡的一页（顶栏由外壳提供，
//   这里只交出 Tab + 主体，灰底由外壳主卡的 surface 承担）。

import 'package:flutter/material.dart';

import '../../core/ai_chat/ai_chat_settings_page.dart';
import '../../core/ai_chat/pi/pi_chat_settings_page.dart';
import '../../design_tokens/spacing.dart';

/// AI 助手设置聚合页：Tab 切换「通用 AI」（Agent/Format/小票 共用）与「pi」。
class AiAssistantSettingsHub extends StatelessWidget {
  const AiAssistantSettingsHub({super.key, this.embedded = false});

  /// true = 只交出 Tab + 主体，供外壳正文主卡内嵌。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tabs = DefaultTabController(
      length: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            labelColor: scheme.primary,
            unselectedLabelColor: scheme.onSurfaceVariant,
            indicatorColor: scheme.primary,
            tabs: const [
              Tab(
                icon: Icon(Icons.assistant, size: 18),
                text: '通用 AI',
                iconMargin: EdgeInsets.zero,
              ),
              Tab(
                icon: Icon(Icons.forum_outlined, size: 18),
                text: 'pi',
                iconMargin: EdgeInsets.zero,
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                // 通用 AI：Agent / Format / 小票 共用同一份 LLM 配置。
                _HubPane(
                  hint: 'Agent、Format、小票 共用此配置',
                  child: const AIChatSettingsPage(embedded: true),
                ),
                _HubPane(
                  hint: 'pi 走独立配置（服务地址 + device token）',
                  child: const PiChatSettingsPage(embedded: true),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (embedded) {
      // 设置页画布配方是灰底 + 卡面 surface；内嵌到正文主卡（surface）时
      // 自己补一层灰底，否则白卡贴在白底上会失去层次。
      return ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: tabs,
      );
    }

    return Scaffold(
      // 灰底画布：对齐 SettingsPageScaffold 家族配方（明度分层，无投影）。
      backgroundColor: scheme.surfaceContainerHighest,
      appBar: AppBar(title: const Text('助手设置')),
      body: tabs,
    );
  }
}

/// 单个 Tab 的容器：顶部一句归属提示 + 设置主体。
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

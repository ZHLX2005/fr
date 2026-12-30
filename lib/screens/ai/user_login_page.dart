// 用户登录页 —— AI 外壳侧栏左下角用户入口直达。
//
// 复用 Lab 的「统一登录」面板（口令 / 扫码登录、登录态与业务令牌两份凭据
// 状态总览、退出登录），不另起一套登录表单：两者调的是同一个
// `UnifiedAuthService`，登录后业务 JWT 直接给语音聊天的 SSE 接口用。

import 'package:flutter/material.dart';

import '../../design_tokens/spacing.dart';
import '../../lab/demos/auth_login/unified_login_panel.dart';

/// AI 外壳正文里的「用户登录」页（embedded：顶栏由外壳统一提供）。
class UserLoginPage extends StatelessWidget {
  const UserLoginPage({super.key, this.embedded = true});

  /// true = 只交出主体，供 AI 外壳正文主卡内嵌；false = 独立路由（带 Scaffold）。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Column(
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
              '登录后语音聊天会在服务端按账号保存会话历史',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const Expanded(child: UnifiedLoginPanel()),
        ],
      ),
    );
    if (embedded) return body;
    return Scaffold(
      backgroundColor: scheme.surfaceContainerHighest,
      appBar: AppBar(title: const Text('用户登录')),
      body: body,
    );
  }
}

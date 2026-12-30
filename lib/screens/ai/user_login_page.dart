// 用户登录页 —— AI 外壳侧栏底栏快速图标钮直达。
//
// 直接复用 Lab 的「统一登录 · 扫码」页（`AuthLoginDemo`）：三个 Tab
// （统一登录 / 扫码批准 / 本机自测）与 Lab 里走 fr://lab/demo/auth-login
// 打开的是同一份实现，不另起一套登录表单：
//   · 统一登录 —— `UnifiedLoginPanel`（口令 / 扫码登录、两份凭据状态、退出）
//   · 扫码批准 —— 真机拍电脑上的码并批准
//   · 本机自测 —— 单设备跑完整登录闭环
// 登录后业务 JWT 直接给语音聊天的 SSE 接口用。

import 'package:flutter/material.dart';

import '../../lab/demos/auth_login_demo.dart';

/// AI 外壳正文里的「用户登录」页（embedded：顶栏由外壳统一提供）。
class UserLoginPage extends StatelessWidget {
  const UserLoginPage({super.key, this.embedded = true});

  /// true = 只交出主体，供 AI 外壳正文主卡内嵌；false = 独立路由（带 Scaffold）。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final body = ColoredBox(
      color: scheme.surface,
      child: AuthLoginDemo().buildPage(context),
    );
    if (embedded) return body;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(title: const Text('用户登录')),
      body: body,
    );
  }
}

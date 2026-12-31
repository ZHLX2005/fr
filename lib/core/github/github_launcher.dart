import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/global/notification/main.dart';

/// 打开 GitHub 网页（仓库 / 提交 / run）。外部浏览器打开，失败给顶部通知。
Future<void> openGithubUrl(BuildContext context, String? url) async {
  final trimmed = url?.trim();
  if (trimmed == null || trimmed.isEmpty) return;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) return;

  try {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      AppNotification.show(
        context,
        '没有可用的浏览器打开该链接',
        type: AppNotificationType.error,
      );
    }
  } catch (e) {
    if (context.mounted) {
      AppNotification.show(
        context,
        '打开链接失败：$e',
        type: AppNotificationType.error,
      );
    }
  }
}

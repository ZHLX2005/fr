import 'package:flutter/material.dart';

import 'github_icons.dart';

/// Actions 状态的统一配色 / 图标 / 文案。
///
/// 色源只走 ColorScheme：成功 = primary、失败 = error、进行中 = tertiary，
/// 未知 = outline。所有页面（仓库页 / Actions 页）共用这一份，避免两处
/// 对「cancelled 算不算失败」给出不同答案。
Color githubRunColor(BuildContext context, String status, String? conclusion) {
  final scheme = Theme.of(context).colorScheme;
  if (status != 'completed') return scheme.tertiary;
  switch (conclusion) {
    case 'success':
      return scheme.primary;
    case 'failure':
    case 'timed_out':
    case 'cancelled':
    case 'action_required':
      return scheme.error;
    default:
      return scheme.outline;
  }
}

String githubRunIcon(String status, String? conclusion) {
  if (status != 'completed') return GithubIconName.clock;
  switch (conclusion) {
    case 'success':
      return GithubIconName.check;
    case 'failure':
    case 'timed_out':
    case 'cancelled':
    case 'action_required':
      return GithubIconName.close;
    default:
      return GithubIconName.info;
  }
}

String githubRunLabel(String status, String? conclusion) {
  if (status == 'queued') return '排队中';
  if (status == 'in_progress') return '进行中';
  if (status != 'completed') return status;
  switch (conclusion) {
    case 'success':
      return '成功';
    case 'failure':
      return '失败';
    case 'cancelled':
      return '已取消';
    case 'timed_out':
      return '超时';
    case 'skipped':
      return '跳过';
    case 'action_required':
      return '需处理';
    default:
      return conclusion ?? '已完成';
  }
}

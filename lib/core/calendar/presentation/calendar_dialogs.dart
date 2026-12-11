// 日历的二次确认弹窗。
//
// 直接复用全局 iOS 弹窗套件（`showIosDialog` + `IosDialogShell`）：16 圆角
// 实底卡 + hairline 分隔动作区 + easeOutBack 过冲入场，破坏性动作红字。
// 旧版是本文件里自绘的「48px 危险色圆图标 + 双按钮」弹窗——一个纯装饰色块，
// 与 iOS 的确认弹窗相去甚远，已整体移除。

import 'package:flutter/material.dart';

import '../../ui/global/dialog/main.dart';

/// 弹出确认弹窗；返回是否点了确认。点遮罩 / 取消返回 false。
Future<bool> showCalendarConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '删除',
  bool danger = true,
}) async {
  final result = await showIosDialog<bool>(
    context: context,
    builder: (ctx) => IosDialogShell(
      title: title,
      message: message,
      actions: [
        IosDialogAction(
          label: '取消',
          onPressed: () => Navigator.of(ctx).pop(false),
        ),
        IosDialogAction(
          label: confirmLabel,
          isDestructive: danger,
          isDefault: !danger,
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
      ],
    ),
  );
  return result ?? false;
}

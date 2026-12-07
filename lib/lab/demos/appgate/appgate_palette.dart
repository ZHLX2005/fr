import 'package:flutter/material.dart';

/// 明文记录的主题色（列表行芯片 / 徽章 / 详情图标共用）。
///
/// 明文态用绿色系编码，但裸 `Colors.green`（shade500）在浅色主题白底上对比度
/// 约 2.8:1（9px 徽章尤其弱）；按亮度选 shade 兼顾明暗两主题的可读性。
Color appGatePlainColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Colors.green.shade300
    : Colors.green.shade700;

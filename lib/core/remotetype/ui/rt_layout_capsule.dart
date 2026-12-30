// lib/core/remotetype/ui/rt_layout_capsule.dart
//
// 布局胶囊：所有布局共用的左上角控件。
//
// 点开 = 布局抽屉（方格网格两组：竖屏在上、横屏在下；右上角「更多设置」入口）。
// 连接状态点 + 当前布局名同在一颗胶囊里——用户随时知道「现在在哪张布局、
// 还在不在连着」，切布局只差一次点按。
//
// 画布（横屏）与写字页（竖屏）用同一份：布局之间是平级的，控件也平级，
// 所以写字页不再单开一套「返回写字」之类的旁门。

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 顶部控件的共用高度：布局胶囊与并排的小圆按钮（返回等）同高。
const double kRtTopControlHeight = 32.0;

/// 共享头部占位高度：浮层头部的总高（上留白 + 控件高 + 下留白）。
/// 写字页内容按它让位；画布是全出血，头部浮在画布左上角。
const double kRtSharedHeaderHeight = 44.0;

/// 左上角布局胶囊：状态点 + 当前布局名 + chevron，点开进布局抽屉。
class RtLayoutCapsule extends StatelessWidget {
  const RtLayoutCapsule({
    super.key,
    required this.connected,
    required this.layoutName,
    required this.onOpen,
    this.reconnecting = false,
    this.awaitingAck = false,
  });

  /// 连接状态（点为连接色，未连为灰）。
  final bool connected;

  /// 当前布局名。
  final String layoutName;

  /// 点开：打开布局抽屉（方格布局网格 + 右上角更多设置入口）。
  final VoidCallback onOpen;

  /// 会话 socket 已断、正在自动重连（与「在线但电脑端没 ACK」区分）。
  final bool reconnecting;

  /// 已连接但最新快照还没收到电脑端 ACK（网络卡顿 / 电脑端阻塞）。
  final bool awaitingAck;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final warn = reconnecting || (connected && awaitingAck);
    final dotColor = reconnecting || (connected && awaitingAck)
        ? cs.tertiary
        : connected
        ? cs.primary
        : cs.outlineVariant;
    // 状态后缀：把「断连重连中」与「在线但电脑端未确认」直接写在胶囊里，
    // 两个「没反应」的根因一眼可辨。
    final statusSuffix = reconnecting
        ? ' · 重连中'
        : (connected && awaitingAck ? ' · 待确认' : '');
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onOpen();
            },
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: kRtTopControlHeight,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: cs.surface.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.7),
                ),
                boxShadow: [
                  BoxShadow(
                    color: cs.shadow.withValues(alpha: 0.10),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 状态点：连接色 + 同色光晕（对齐原型 dot halo）；重连中 /
                  // 等电脑端确认时转警示色。
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: dotColor,
                      boxShadow: connected && !awaitingAck && !reconnecting
                          ? [
                              BoxShadow(
                                color: cs.primary.withValues(alpha: 0.25),
                                spreadRadius: 2.5,
                              ),
                            ]
                          : (warn
                                ? [
                                    BoxShadow(
                                      color: dotColor.withValues(alpha: 0.25),
                                      spreadRadius: 2.5,
                                    ),
                                  ]
                                : null),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(
                      '$layoutName$statusSuffix',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.expand_more,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

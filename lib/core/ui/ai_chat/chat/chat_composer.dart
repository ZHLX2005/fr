// lib/core/ui/ai_chat/chat/chat_composer.dart
// 聊天域通用输入条（任务 #65：对话框抽离为全局组件，Agent / pi 共用）。
//
// 为什么是一体式胶囊（PiComposer 的成熟形态，反哺 Agent）：Material 默认
// `OutlineInputBorder` 输入框 + 独立圆形发送钮是「套壳感」的来源——输入框
// 与按钮是两个贴上去的块，而不是一个「输入条」。这里把 输入 + 动作 收进
// 同一个胶囊：中性底（onSurface 派生浅色，FR 规则：强调只由描边承载，
// 禁止 accent 派生浅底）+ 细描边 + 36dp 主色圆钮。
//
// 行为沿用 pi 十八轮复评打磨出的语义（勿回退）：
// - 回车发送（硬件键盘）、Shift+Enter 换行；软键盘回车是换行键；
//   IME 组合期间回车 = 确认候选词，不发送（中文输入法守卫）。
// - 超长输入在 140px 上限内由 TextField 自带滚动内滚（不嵌套外层滚动）。
// - 生成中发送键变停止键（一次点击语义随状态切换）。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'main.dart';

/// 聊天输入条。附件/停止等动作全部可选——传 null 就不渲染对应按钮。
class ChatComposer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;

  /// 发送回调（回车 / 发送钮）。null 时发送钮置灰。
  final VoidCallback? onSend;

  /// 附件入口（相册）。null 不渲染附件钮。
  final VoidCallback? onAttach;

  /// 拍照入口（附件按钮长按）。
  final VoidCallback? onAttachCamera;

  /// 中止回调：非 null 且 [sending] 时发送键变停止键。
  final VoidCallback? onStop;

  /// 生成中（发送键转圈置灰）。
  final bool sending;

  /// 会话/连接建立中（与 [sending] 同视为忙，但不可停止）。
  final bool busy;

  final bool autofocus;
  final String? hintText;

  const ChatComposer({
    super.key,
    required this.controller,
    this.focusNode,
    this.onSend,
    this.onAttach,
    this.onAttachCamera,
    this.onStop,
    this.sending = false,
    this.busy = false,
    this.autofocus = false,
    this.hintText,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final dark = t.brightness == Brightness.dark;
    // 与 PiChatColors 同公式：中性 onSurface 派生底 + 细描边
    // （强调只由描边承载，禁止 accent 派生浅底）。
    final surface = Color.alphaBlend(
      cs.onSurface.withValues(alpha: dark ? 0.05 : 0.03),
      cs.surface,
    );
    final border = cs.onSurface.withValues(alpha: dark ? 0.10 : 0.07);
    final isBusy = sending || busy;

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(PiChatTokens.rLg),
        border: Border.all(color: border),
      ),
      padding: const EdgeInsets.all(PiChatTokens.s2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (onAttach != null)
            _ComposerIconButton(
              icon: Icons.add_photo_alternate_outlined,
              tooltip: '添加图片（长按拍照）',
              onTap: isBusy ? null : onAttach,
              onLongPress: isBusy ? null : onAttachCamera,
            ),
          Expanded(
            child: ConstrainedBox(
              // 单行时与按钮等高（垂直居中），多行时自增高；140px 上限内
              // 由 TextField 自带的 EditableText 滚动内滚（不嵌套外层滚动）。
              constraints: const BoxConstraints(minHeight: 36, maxHeight: 140),
              child: Focus(
                // 回车语义：硬件键盘 Enter 发送、Shift+Enter 换行；软键盘
                // 回车是换行键。IME 组合期间回车 = 确认候选词，不发送。
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.enter &&
                      !HardwareKeyboard.instance.isShiftPressed) {
                    if (controller.value.composing != TextRange.empty) {
                      return KeyEventResult.ignored;
                    }
                    onSend?.call();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  autofocus: autofocus,
                  maxLines: null,
                  minLines: 1,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  onSubmitted: (_) => onSend?.call(),
                  onChanged: (_) {
                    // 超长输入接近顶到上限时轻震一下（折行数近似）。
                    if (controller.text.length > 200 &&
                        controller.selection.baseOffset < 30) {
                      HapticFeedback.selectionClick();
                    }
                  },
                  cursorColor: cs.primary,
                  cursorRadius: const Radius.circular(2),
                  style: t.textTheme.bodyMedium?.copyWith(height: 1.45),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: PiChatTokens.s2,
                      vertical: PiChatTokens.s2 + 1,
                    ),
                    hintText: hintText ?? '发消息…',
                    hintStyle: t.textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: PiChatTokens.s1),
          _ComposerSendButton(
            sending: sending,
            busy: busy,
            onSend: onSend,
            onStop: onStop,
          ),
        ],
      ),
    );
  }
}

/// 输入条左侧的低调图标钮（无底色，仅图标；禁用态降透明）。
class _ComposerIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const _ComposerIconButton({
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(PiChatTokens.rPill),
        child: Padding(
          padding: const EdgeInsets.all(PiChatTokens.s2),
          child: Icon(
            icon,
            size: 20,
            color: onTap == null
                ? t.colorScheme.onSurface.withValues(alpha: 0.3)
                : t.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}

/// 发送/停止按钮：一次点击语义随状态切换。
/// 空闲 = 36dp 主色圆 + 上箭头；生成中 = 停止键（可点）或转圈（不可点）。
class _ComposerSendButton extends StatelessWidget {
  final bool sending;
  final bool busy;
  final VoidCallback? onSend;
  final VoidCallback? onStop;

  const _ComposerSendButton({
    required this.sending,
    required this.busy,
    this.onSend,
    this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isBusy = sending || busy;
    // 生成中 → 停止键（可点）；其它忙态 → 转圈（不可点）
    final showStop = sending && onStop != null;
    return AnimatedContainer(
      duration: PiChatTokens.fast,
      curve: PiChatTokens.ease,
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: isBusy ? cs.onSurface.withValues(alpha: 0.08) : cs.primary,
        shape: BoxShape.circle,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: showStop ? onStop : (isBusy ? null : onSend),
          customBorder: const CircleBorder(),
          child: Center(
            child: showStop
                ? Icon(Icons.stop_rounded, size: 20, color: cs.onSurface)
                : isBusy
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: cs.onSurface.withValues(alpha: 0.5),
                        ),
                      )
                    : Icon(Icons.arrow_upward_rounded,
                        size: 20, color: cs.onPrimary),
          ),
        ),
      ),
    );
  }
}

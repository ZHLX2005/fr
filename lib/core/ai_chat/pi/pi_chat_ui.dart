import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../ui/ai_chat/chat/chat_composer.dart';
import '../../ui/ai_chat/chat/main.dart';

/// 自绘输入区：一体式胶囊（无 Material 的 OutlineInputBorder 方框感）。
///
/// 任务 #65 起只是全局 [ChatComposer] 的 pi 侧壳——行为（回车语义/IME 守卫/
/// 附件长按拍照/停止键）与视觉（胶囊、36dp 圆钮）都收敛到聊天域组件里，
/// 这里保留类与参数是为了 pi_chat_page 的调用点不动。
class PiComposer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final VoidCallback? onSend;
  final VoidCallback? onAttach;

  /// 中止（生成中时发送键变停止键 —— 评 P4：此前只有 AppBar 小图标，
  /// 移动端单手够不到）。
  final VoidCallback? onStop;

  /// 拍照入口（附件按钮长按）。
  final VoidCallback? onAttachCamera;
  final bool sending;
  final bool creating;

  const PiComposer({
    super.key,
    required this.controller,
    this.focusNode,
    this.onSend,
    this.onAttach,
    this.onAttachCamera,
    this.onStop,
    this.sending = false,
    this.creating = false,
  });

  @override
  Widget build(BuildContext context) {
    return ChatComposer(
      controller: controller,
      focusNode: focusNode,
      hintText: '发消息…',
      onSend: onSend,
      onAttach: onAttach,
      onAttachCamera: onAttachCamera,
      onStop: onStop,
      sending: sending,
      busy: creating,
      // ★ 进页面即可打字（重构时误删，复评 P1）
      autofocus: true,
    );
  }
}


/// 工具活动行：细边框卡片而非实心块（agent 干活时的「过程感」）。
/// 长任务下固定 maxHeight + 内部滚动（信息全保留，不再顶爆气泡）。
class PiToolStrip extends StatelessWidget {
  final String text;

  const PiToolStrip({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final colors = PiChatColors.of(t);
    final lineCount = text.split('\n').length;
    final isLong = lineCount > 4;
    final shown = isLong
        ? '${text.split('\n').take(4).join('\n')}\n…等 ${lineCount - 4} 步'
        : text;

    return Container(
      margin: const EdgeInsets.only(bottom: PiChatTokens.s2),
      decoration: BoxDecoration(
        color: colors.toolSurface,
        borderRadius: BorderRadius.circular(PiChatTokens.rSm),
        border: Border.all(color: colors.bubbleBorder),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 96),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: PiChatTokens.s3, vertical: PiChatTokens.s2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.terminal_rounded,
                  size: 13, color: colors.metaText.withValues(alpha: 0.9)),
              const SizedBox(width: PiChatTokens.s2),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  child: Text(
                    shown,
                    style: t.textTheme.labelSmall?.copyWith(
                      color: colors.metaText,
                      height: 1.45,
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ),
              if (isLong)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 2),
                  child: Icon(Icons.more_horiz,
                      size: 12,
                      color: colors.metaText.withValues(alpha: 0.6)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 待发图片缩略图（右上角删除）。
///
/// base64 解码只在 build 时按 content 缓存一次 —— 此前每帧 new MemoryImage
/// 导致 ImageCache 永不命中（每 50ms 全量解码 1600px JPEG，复评 P2-1）。
/// 缩略图 bytes 缓存。
///
/// 为什么必须有：`base64Decode` 每次返回**新** Uint8List，而 `Uint8List ==`
/// 是身份比较 → `MemoryImage` 每次 build 都是新 provider → ImageCache 永不
/// 命中 → 流式期间每 50ms 重解码一次 1600px JPEG（第 12 次复评探针实锤：
/// 4 次 build 后 imageCache 1→4）。按 base64 字符串缓存 bytes 即可命中。
final Map<String, Uint8List> _thumbBytesCache = {};

Uint8List _bytesOf(String base64) =>
    _thumbBytesCache.putIfAbsent(base64, () => base64Decode(base64));

class PiPendingThumb extends StatelessWidget {
  final String base64;
  final VoidCallback onRemove;

  const PiPendingThumb({super.key, required this.base64, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: PiChatTokens.s2),
      child: Stack(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(PiChatTokens.rSm),
              border: Border.all(color: PiChatColors.of(t).bubbleBorder),
              image: DecorationImage(
                image: MemoryImage(_bytesOf(base64)),
                fit: BoxFit.cover,
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            child: GestureDetector(
              onTap: onRemove,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: t.colorScheme.error,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, size: 12, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

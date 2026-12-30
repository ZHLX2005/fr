// lib/core/remotetype/ui/rt_input_view.dart
//
// 输入页 UI（纯展示）：顶部工具行（快捷键/历史/清空/重放，右对齐）+
// 快捷键托盘 + 固定高度 composer 浮卡（同步轻闪 / 字数）。
// 全页面布局：本视图自身不做底栏避让——主壳底栏是 Stack 浮层，是否预留
// 高度由 rt_page 按「底栏在场 && 键盘收起」包 Padding（全屏/触摸板不预留）；
// composer 固定高度、不随键盘响应式伸缩——expands 输入框高度抖动会
// 让 IME 重建合成区、把换行搅进正文（已踩坑：换行越打越多）。
// 语音不再由 demo 内置（原 mic 大按钮 + speech_to_text 已移除）：用户用手机
// 输入法自带的语音听写，识别文本直接落进输入框，走同一条全文同步管线。
// 同步触发、连接状态都在 rt_page / rt_text_sync，这里只收 props 和回调。

import 'package:flutter/material.dart';

import '../../../core/theme/context/colors.dart';
import '../../ui/global/ios/main.dart' show IosPopoverItem, showIosPopover;
import '../data/rt_constants.dart';
import '../data/rt_input_text.dart';
import '../data/rt_prefs.dart';
import 'rt_shortcut_bar.dart';

/// 输入页（= 「写字」布局的固定形态）。
///
/// 顶部工具行四个功能按钮，从左到右固定顺序：快捷键 / 历史 / 清空 / 重放，
/// 整体收右对齐：
///   · 历史从快捷键托盘搬到这里——历史不是快捷区的功能；
///   · 「快捷键」本身成为一颗按钮，点开 iOS 贴锚点弹出菜单，里面只列
///     「显示」（托盘外观）与「编排」（快捷键列表编排）两项。
///
/// 会弹菜单 / 抽屉的按钮（快捷键 / 历史）先主动收掉输入框焦点：输入框
/// 可能仍握着焦点（用户按返回键隐藏 IME 后焦点不会自动丢），菜单一关，
/// 框架把焦点还回输入框 → 输入法被重新拉起，和刚弹出的抽屉抢屏。
/// 回车注入方式（发送 / 换行）归 RT 设置管并持久化（见
/// settings/rt_settings_page.dart）。
///
/// 输入框头部常驻一个零宽虚拟字符（见 data/rt_input_text.dart）：可见内容
/// 为空时按手机键盘退格可删掉它，同步管线据此向 PC 映射一次 backspace。
class RtInputView extends StatelessWidget {
  const RtInputView({
    super.key,
    required this.controller,
    required this.syncFlash,
    required this.onClear,
    required this.onReplay,
    required this.onComposerTapOutside,
    required this.onTextChanged,
    required this.shortcuts,
    required this.barDisplay,
    required this.connected,
    required this.firingId,
    required this.onFire,
    required this.onEdit,
    required this.onHistory,
    required this.onBarDisplay,
    this.onFloating,
    this.floatingActive = false,
  });

  final TextEditingController controller;

  /// 「已同步」轻闪（对齐原型 composer sync flash）。
  final bool syncFlash;

  final VoidCallback onClear;

  /// 重放当前输入框全文：PC 端焦点丢失时注入没落进目标框，用这个原样重打。
  final VoidCallback onReplay;

  /// 点到输入框外：composing 还挂着时补发一笔（收尾兜底）。
  final VoidCallback onComposerTapOutside;

  /// 每次文本变化（页面 setState 刷新字数——对齐原行为）。
  final VoidCallback onTextChanged;

  // 快捷键托盘直通参数
  final List<RtShortcutItem> shortcuts;
  final RtBarDisplay barDisplay;
  final bool connected;
  final String? firingId;
  final Future<void> Function(RtShortcutItem item) onFire;
  final VoidCallback onEdit;
  final VoidCallback onHistory;
  final VoidCallback onBarDisplay;

  /// 系统悬浮窗开关（可选：未提供时工具行不出现「悬浮窗」按钮）。
  final VoidCallback? onFloating;

  /// 悬浮窗当前是否显示（按钮高亮态）。
  final bool floatingActive;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cs = c.scheme;
    final visibleText = rtVisibleText(controller.text);
    final charCount = visibleText.characters.length;
    // 对齐原型：composer 固定矮卡——expands 输入框随键盘伸缩时 IME 会重建
    // 合成区、往正文里搅换行（bug 根因），所以高度钉死、页面不做键盘避让。
    const double fieldHeight = 148;

    // 全页面：底栏是 main_screen 的 Stack 浮层，避让预留由 rt_page 按底栏
    // 是否在场包 Padding；内容整体贴上排布。
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 顶部工具行：四个功能按钮全部右对齐，从左到右固定为
            // 快捷键 / 历史 / 清空 / 重放。
            // 「快捷键」点开 iOS 贴锚点弹出菜单——只列显示与编排两项。
            Row(
              children: [
                const Spacer(),
                if (onFloating != null) ...[
                  _FlatMiniBtn(
                    label: floatingActive ? '悬浮窗·开' : '悬浮窗',
                    active: floatingActive,
                    onTap: onFloating!,
                  ),
                  const SizedBox(width: 6),
                ],
                Builder(
                  builder: (anchorContext) => _FlatMiniBtn(
                    label: '快捷键',
                    onTap: () {
                      // 先收掉输入框焦点，避免菜单关闭时 IME 被重新拉起。
                      FocusManager.instance.primaryFocus?.unfocus();
                      showIosPopover(
                        context: context,
                        anchorContext: anchorContext,
                        width: 200,
                        items: [
                          IosPopoverItem(
                            icon: Icons.tune,
                            label: '显示',
                            onTap: onBarDisplay,
                          ),
                          IosPopoverItem(
                            icon: Icons.edit_outlined,
                            label: '编排',
                            onTap: onEdit,
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(width: 6),
                _FlatMiniBtn(
                  label: '历史',
                  onTap: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    onHistory();
                  },
                ),
                const SizedBox(width: 6),
                _FlatMiniBtn(label: '清空', onTap: onClear),
                const SizedBox(width: 6),
                _FlatMiniBtn(label: '重放', onTap: onReplay),
              ],
            ),
            const SizedBox(height: 10),
            RtShortcutBar(
              shortcuts: shortcuts,
              display: barDisplay,
              connected: connected,
              firingId: firingId,
              onFire: onFire,
            ),
            const SizedBox(height: 12),
            AnimatedScale(
              scale: syncFlash ? 1.01 : 1.0,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              child: Material(
                color: c.surface,
                elevation: syncFlash ? 3 : 1,
                shadowColor: cs.shadow.withValues(alpha: 0.1),
                surfaceTintColor: Colors.transparent,
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  height: fieldHeight,
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            TextField(
                              controller: controller,
                              onChanged: (_) => onTextChanged(),
                              onTapOutside: (_) {
                                if (controller.value.composing !=
                                    TextRange.empty) {
                                  onComposerTapOutside();
                                }
                              },
                              maxLines: null,
                              expands: true,
                              // 头部虚拟字符占 1 个字符位，上限 +1；可见字数
                              // 由下方自定义计数按 rtVisibleText 统计。
                              maxLength: kRtMaxTextLength + 1,
                              textAlignVertical: TextAlignVertical.top,
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.45,
                                color: c.text,
                              ),
                              cursorColor: cs.primary,
                              // 对齐原型 .composer textarea：无描边、透明底，
                              // 焦点也不出框。hint 改用上面叠层——控制器常驻
                              // 虚拟字符，hintText 永远不会显示。
                              decoration: InputDecoration(
                                filled: false,
                                isDense: true,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                errorBorder: InputBorder.none,
                                focusedErrorBorder: InputBorder.none,
                                contentPadding: const EdgeInsets.fromLTRB(
                                  16,
                                  16,
                                  16,
                                  6,
                                ),
                                counterText: '',
                              ),
                            ),
                            if (visibleText.isEmpty)
                              Positioned(
                                left: 16,
                                top: 16,
                                right: 16,
                                child: IgnorePointer(
                                  child: Text(
                                    '打字或语音听写，内容会同步到电脑…',
                                    style: TextStyle(
                                      fontSize: 17,
                                      height: 1.45,
                                      color: c.textMuted.withValues(alpha: 0.7),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                        child: Row(
                          children: [
                            AnimatedOpacity(
                              opacity: syncFlash ? 1 : 0,
                              duration: const Duration(milliseconds: 220),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.primary,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '已同步',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onPrimary,
                                  ),
                                ),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '$charCount/$kRtMaxTextLength',
                              style: TextStyle(
                                fontSize: 11,
                                color: c.textMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 工具行按钮：快捷键 / 历史 / 清空 / 重放 同一颗浮卡样式，与原型 .btn 一致。
class _FlatMiniBtn extends StatelessWidget {
  const _FlatMiniBtn({
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cs = c.scheme;
    return Material(
      color: active ? cs.primary : c.surface,
      elevation: active ? 2 : 1,
      shadowColor: cs.shadow.withValues(alpha: 0.06),
      surfaceTintColor: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: active ? cs.onPrimary : c.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// 回车注入方式小开关（发送 / 换行）已搬到 RT 设置页并持久化——
/// 写字页是固定形态，不再带这颗开关（见 settings/rt_settings_page.dart）。

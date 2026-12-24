// RemoteType 手机输入框的「头部虚拟字符」与可见文本工具。
//
// 场景：手机键盘的退格只有在输入框里还有可删字符时才会产生文本变更；输入
// 框一旦完全为空，再按退格没有任何事件，PC 端就收不到「再删一个」。解法是
// 让输入框永远在头部带一个零宽虚拟字符（U+200B）：可见内容为空时它仍占
// 一个字符位，用户按手机键盘退格删掉它 → 同步管线识别为「空框退格」→ 向
// PC 发一次 backspace 热键，并立刻把虚拟字符补回，输入框永远不会空到删不动。
//
// 所有同步 / 字数 / 历史只认可见文本（[rtVisibleText]）——虚拟字符不进协议
// 也不进字数统计。

import 'package:flutter/widgets.dart';

/// 头部虚拟字符（零宽空格）：用户看不见、但算一个可被退格删掉的字符。
const String kRtVirtualChar = '​';

/// 原始控制器文本里是否带虚拟字符。
bool rtHasVirtualChar(String raw) => raw.contains(kRtVirtualChar);

/// 可见文本：去掉全部虚拟字符（正常只有头部一个）。
String rtVisibleText(String raw) {
  if (!raw.contains(kRtVirtualChar)) return raw;
  return raw.replaceAll(kRtVirtualChar, '');
}

/// raw 中 [offset] 之前有多少个可见字符（虚拟字符不计）。
int _visibleOffset(String raw, int offset) {
  final end = offset.clamp(0, raw.length);
  var n = 0;
  for (var i = 0; i < end; i++) {
    if (raw.codeUnitAt(i) != 0x200B) n++;
  }
  return n;
}

/// 把控制器值规整成「头部恰好一个虚拟字符 + 可见文本」。
///
/// 选区与合成区按可见字符序号映射（所有偏移至少落在虚拟字符之后），因此
/// 空框里点到最左边、或在虚拟字符前插入字符，都会自动收紧到不变量。
/// 已经规整的值原样返回同一实例，调用方可用 [identical] 判断要不要写回。
TextEditingValue rtNormalizeInputValue(TextEditingValue v) {
  final raw = v.text;
  final visible = rtVisibleText(raw);
  final text = kRtVirtualChar + visible;
  final sel = v.selection;
  final nextSel = TextSelection(
    baseOffset: 1 + _visibleOffset(raw, sel.baseOffset),
    extentOffset: 1 + _visibleOffset(raw, sel.extentOffset),
    affinity: sel.affinity,
    isDirectional: sel.isDirectional,
  );
  var nextComposing = v.composing;
  if (nextComposing.isValid) {
    nextComposing = TextRange(
      start: 1 + _visibleOffset(raw, nextComposing.start),
      end: 1 + _visibleOffset(raw, nextComposing.end),
    );
  }
  if (text == raw && nextSel == sel && nextComposing == v.composing) {
    return v;
  }
  return v.copyWith(text: text, selection: nextSel, composing: nextComposing);
}

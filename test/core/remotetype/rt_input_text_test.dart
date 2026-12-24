// 手机输入框「头部虚拟字符」与可见文本工具测试。
//
// 契约：
//   · 可见文本 = 原始文本去掉零宽虚拟字符；
//   · 规整后永远「头部恰好一个虚拟字符 + 可见文本」，选区 / 合成区跟着可见
//     字符序号搬移（空框点到最左 → 自动落到虚拟字符之后，退格才删得到它）；
//   · 已规整的值原样返回（identical），不产生无谓的写回。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_input_text.dart';

void main() {
  group('rtVisibleText / rtHasVirtualChar', () {
    test('去掉头部虚拟字符', () {
      expect(kRtVirtualChar, '​');
      expect(rtVisibleText('$kRtVirtualChar你好'), '你好');
      expect(rtHasVirtualChar('$kRtVirtualChar你好'), isTrue);
    });

    test('普通文本原样（不误伤）', () {
      expect(rtVisibleText('你好abc'), '你好abc');
      expect(rtVisibleText(''), '');
      expect(rtHasVirtualChar('你好abc'), isFalse);
    });

    test('只在中间的虚拟字符也算虚拟字符（一律剔除）', () {
      expect(rtVisibleText('a${kRtVirtualChar}b'), 'ab');
    });
  });

  group('rtNormalizeInputValue', () {
    test('空框：头部补虚拟字符，光标落到其后', () {
      const v = TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
      final n = rtNormalizeInputValue(v);
      expect(n.text, kRtVirtualChar);
      expect(n.selection.baseOffset, 1);
      expect(n.selection.extentOffset, 1);
    });

    test('缺虚拟字符的文本：补到头部，光标按可见序号右移一位', () {
      const v = TextEditingValue(
        text: 'ab',
        selection: TextSelection.collapsed(offset: 1),
      );
      final n = rtNormalizeInputValue(v);
      expect(n.text, '${kRtVirtualChar}ab');
      expect(n.selection.baseOffset, 2); // 仍在 a 后面
    });

    test('空框里点到最左（offset=0）：光标收到虚拟字符之后', () {
      const v = TextEditingValue(
        text: kRtVirtualChar,
        selection: TextSelection.collapsed(offset: 0),
      );
      final n = rtNormalizeInputValue(v);
      expect(n.text, kRtVirtualChar);
      expect(n.selection.baseOffset, 1);
    });

    test('虚拟字符不在头部：搬到头部，选区仍对应同一可见位置', () {
      const v = TextEditingValue(
        text: 'a${kRtVirtualChar}b',
        selection: TextSelection.collapsed(offset: 3),
      );
      final n = rtNormalizeInputValue(v);
      expect(n.text, '${kRtVirtualChar}ab');
      expect(n.selection.baseOffset, 3);
    });

    test('已规整的值原样返回（identical）', () {
      const v = TextEditingValue(
        text: '$kRtVirtualChar你好',
        selection: TextSelection.collapsed(offset: 3),
      );
      expect(identical(rtNormalizeInputValue(v), v), isTrue);
    });

    test('合成区跟着可见序号搬移', () {
      const v = TextEditingValue(
        text: 'ni',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      );
      final n = rtNormalizeInputValue(v);
      expect(n.text, '${kRtVirtualChar}ni');
      expect(n.composing, const TextRange(start: 1, end: 3));
    });
  });
}

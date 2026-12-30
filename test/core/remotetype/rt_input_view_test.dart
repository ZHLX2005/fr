// 写字页（RtInputView）顶部工具行测试：
//   · 头部四颗功能按钮从左到右固定为：快捷键 / 历史 / 清空 / 重放——全部对齐右边、
//     同一行同一高度；历史不再属于快捷键托盘；
//   · 点「快捷键」弹出 iOS 贴锚点菜单，只列「显示」「编排」两项，点哪项触发
//     对应回调；直接点「历史」触发历史回调；打开菜单 / 抽屉前先收掉输入框
//     焦点，菜单关闭后不会把 IME 重新拉起；
//   · 头部虚拟字符不进字数统计、不挡提示：可见为空时显示提示与 0/5000，
//     有可见内容后提示消失、字数按可见文本算。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_constants.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_input_text.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_prefs.dart';
import 'package:xiaodouzi_fr/core/remotetype/ui/rt_input_view.dart';

class _Counters {
  int clear = 0, replay = 0, edit = 0, history = 0, display = 0;
}

Widget _host(
  TextEditingController controller,
  _Counters c, {
  List<RtShortcutItem> shortcuts = const [],
}) {
  return MaterialApp(
    home: Scaffold(
      body: RtInputView(
        controller: controller,
        syncFlash: false,
        onClear: () => c.clear++,
        onReplay: () => c.replay++,
        onComposerTapOutside: () {},
        onTextChanged: () {},
        shortcuts: shortcuts,
        barDisplay: RtBarDisplay.defaults,
        connected: true,
        firingId: null,
        onFire: (_) async {},
        onEdit: () => c.edit++,
        onHistory: () => c.history++,
        onBarDisplay: () => c.display++,
      ),
    ),
  );
}

TextEditingController _emptyController() => TextEditingController.fromValue(
  TextEditingValue(
    text: kRtVirtualChar,
    selection: TextSelection.collapsed(offset: kRtVirtualChar.length),
  ),
);

void main() {
  testWidgets('头部四个功能按钮：快捷键/历史/清空/重放，同一行且对齐右边', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = _emptyController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_host(controller, _Counters()));
    await tester.pumpAndSettle();

    final shortcut = tester.getRect(find.text('快捷键'));
    final history = tester.getRect(find.text('历史'));
    final clear = tester.getRect(find.text('清空'));
    final replay = tester.getRect(find.text('重放'));

    // 四颗按钮同一行、同一高度
    expect(shortcut.top, history.top);
    expect(history.top, clear.top);
    expect(clear.top, replay.top);
    // 顺序从左到右固定：快捷键 → 历史 → 清空 → 重放
    expect(shortcut.left, lessThan(history.left));
    expect(history.left, lessThan(clear.left));
    expect(clear.left, lessThan(replay.left));
    // 整组靠右（四颗按钮只占右侧一段，不是铺满整行）
    expect(shortcut.left, greaterThan(390 * 0.25));
    // 最右一颗离右边缘只差页面内边距 16 + 按钮内边距 14
    expect(390 - replay.right, lessThan(40));
    // 托盘里不再有「显示」「编排」常驻按钮
    expect(find.text('显示'), findsNothing);
    expect(find.text('编排'), findsNothing);
    // 悬浮窗入口只在页面共享头部（右上角图标），工具行不再重复放按钮
    expect(find.text('悬浮窗'), findsNothing);
    expect(find.text('悬浮窗·开'), findsNothing);
  });

  testWidgets('快捷键按钮弹 iOS 贴锚点菜单：只列显示/编排，点选各回各的回调', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = _emptyController();
    addTearDown(controller.dispose);
    final c = _Counters();
    await tester.pumpWidget(_host(controller, c));
    await tester.pumpAndSettle();

    await tester.tap(find.text('快捷键'));
    await tester.pumpAndSettle();
    expect(find.text('显示'), findsOneWidget);
    expect(find.text('编排'), findsOneWidget);

    await tester.tap(find.text('显示'));
    await tester.pumpAndSettle();
    expect(c.display, 1);
    expect(find.text('显示'), findsNothing);

    await tester.tap(find.text('快捷键'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编排'));
    await tester.pumpAndSettle();
    expect(c.edit, 1);
    expect(find.text('编排'), findsNothing);
  });

  testWidgets('快捷键 / 历史 / 清空 / 重放 直接触发各自回调', (tester) async {
    final controller = _emptyController();
    addTearDown(controller.dispose);
    final c = _Counters();
    await tester.pumpWidget(_host(controller, c));
    await tester.pumpAndSettle();

    await tester.tap(find.text('清空'));
    await tester.tap(find.text('重放'));
    await tester.tap(find.text('历史'));
    await tester.pump();
    expect(c.clear, 1);
    expect(c.replay, 1);
    expect(c.history, 1);
  });

  testWidgets('点快捷键 / 历史先收键盘：菜单关闭后不把 IME 重新拉起', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = _emptyController();
    addTearDown(controller.dispose);
    final c = _Counters();
    await tester.pumpWidget(_host(controller, c));
    await tester.pumpAndSettle();

    // 输入框拿到焦点 → IME 拉起；再模拟用户按返回键隐藏键盘（焦点仍留在输入框）。
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    tester.testTextInput.hide();
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);

    // 点「快捷键」→「显示」：菜单关闭后 IME 不应被焦点回还重新拉起。
    await tester.tap(find.text('快捷键'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示'));
    await tester.pumpAndSettle();
    expect(c.display, 1);
    expect(
      tester.testTextInput.isVisible,
      isFalse,
      reason: '菜单关闭时焦点已从输入框收走，输入法不应重新弹出',
    );

    // 键盘仍开着时点「快捷键」→「编排」：打开菜单就先收键盘，关菜单也不回弹。
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('快捷键'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse, reason: '打开菜单即收键盘');
    await tester.tap(find.text('编排'));
    await tester.pumpAndSettle();
    expect(c.edit, 1);
    expect(tester.testTextInput.isVisible, isFalse);

    // 直接点「历史」同样先收键盘。
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('历史'));
    await tester.pumpAndSettle();
    expect(c.history, 1);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('虚拟字符不进字数、不挡提示', (tester) async {
    final controller = _emptyController();
    addTearDown(controller.dispose);
    final c = _Counters();

    await tester.pumpWidget(_host(controller, c));
    await tester.pumpAndSettle();
    expect(find.text('打字或语音听写，内容会同步到电脑…'), findsOneWidget);
    expect(find.text('0/$kRtMaxTextLength'), findsOneWidget);

    // 有可见内容：提示消失，字数只算可见文本（虚拟字符不计）
    controller.value = TextEditingValue(
      text: '${kRtVirtualChar}abc',
      selection: TextSelection.collapsed(offset: kRtVirtualChar.length + 3),
    );
    await tester.pumpWidget(_host(controller, c));
    await tester.pumpAndSettle();
    expect(find.text('打字或语音听写，内容会同步到电脑…'), findsNothing);
    expect(find.text('3/$kRtMaxTextLength'), findsOneWidget);
  });
}

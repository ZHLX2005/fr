// 远程输入快捷键相关抽屉测试：全部改用 iOS 抽屉组件（IosSheet）——
//   · 头部左 ✕ 关闭 / 右 ✓ 确认（kIosSheetCloseKey / kIosSheetConfirmKey）；
//   · 底部不再有「取消 / 完成」按钮；
//   · ✓ 带回结果、✕ 返回 null；列表编排 / 单条编辑 / 录键 / 显示配置 / 历史。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_prefs.dart';
import 'package:xiaodouzi_fr/core/remotetype/ui/rt_shortcut_bar.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';

class _Box<T> {
  T? value;
  bool done = false;
}

/// 泵一个「打开抽屉」宿主；[open] 在按钮回调里调用。
Future<_Box<T>> _open<T>(
  WidgetTester tester,
  Future<T?> Function(BuildContext context) open,
) async {
  final box = _Box<T>();
  // 手机竖屏尺寸：抽屉宽度按手机口径排，虚拟键盘才不会撞到桌面端 640 封顶。
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                box.value = await open(context);
                box.done = true;
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  return box;
}

void main() {
  testWidgets('显示抽屉：iOS 头部 ✕/✓、无底部完成键；切开关后 ✓ 返回新配置', (tester) async {
    final box = await _open<RtBarDisplay>(
      tester,
      (ctx) => showRtBarDisplaySheet(
        context: ctx,
        current: const RtBarDisplay(showDetail: false, rows: 1),
      ),
    );
    expect(find.text('快捷键显示'), findsOneWidget);
    expect(find.byKey(kIosSheetCloseKey), findsOneWidget);
    expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);
    expect(find.text('完成'), findsNothing, reason: '确认收进头部，底部不再有完成键');

    await tester.tap(find.text('双行排列'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(kIosSheetConfirmKey));
    await tester.pumpAndSettle();
    expect(box.done, isTrue);
    expect(box.value?.rows, 2);
  });

  testWidgets('显示抽屉：点 ✕ 关闭返回 null', (tester) async {
    final box = await _open<RtBarDisplay>(
      tester,
      (ctx) => showRtBarDisplaySheet(
        context: ctx,
        current: const RtBarDisplay(showDetail: false, rows: 1),
      ),
    );
    await tester.tap(find.byKey(kIosSheetCloseKey));
    await tester.pumpAndSettle();
    expect(box.done, isTrue);
    expect(box.value, isNull);
  });

  testWidgets('编排抽屉：标题带条数，✓ 返回当前列表，无底部完成键', (tester) async {
    final current = kDefaultRtShortcuts().take(2).toList();
    final box = await _open<List<RtShortcutItem>>(
      tester,
      (ctx) => showRtShortcutListEditor(context: ctx, current: current),
    );
    expect(find.text('编排快捷键（2）'), findsOneWidget);
    expect(find.byKey(kIosSheetCloseKey), findsOneWidget);
    expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);
    expect(find.text('完成'), findsNothing);
    expect(find.text('+ 新增'), findsOneWidget);

    await tester.tap(find.byKey(kIosSheetConfirmKey));
    await tester.pumpAndSettle();
    expect(box.done, isTrue);
    expect(box.value, hasLength(2));
  });

  testWidgets('单条编辑抽屉：标题编辑态，✓ 返回改后的条目', (tester) async {
    final initial = RtShortcutItem.single(
      id: 'x',
      label: 'Win+R',
      keys: const ['win', 'r'],
    );
    final box = await _open<RtShortcutItem>(
      tester,
      (ctx) => showRtShortcutItemEditor(context: ctx, initial: initial),
    );
    expect(find.text('编辑快捷键'), findsOneWidget);
    expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);
    expect(find.text('取消'), findsNothing);
    expect(find.text('完成'), findsNothing);

    await tester.tap(find.byKey(kIosSheetConfirmKey));
    await tester.pumpAndSettle();
    expect(box.done, isTrue);
    expect(box.value?.label, 'Win+R');
    expect(box.value?.chords.single.keys, ['win', 'r']);
  });

  testWidgets('录键抽屉：标题点键录一组，点主键即带回该 chord', (tester) async {
    final box = await _open<RtChord>(
      tester,
      (ctx) => showRtChordComposer(context: ctx),
    );
    expect(find.text('点键录一组'), findsOneWidget);
    expect(find.byKey(kIosSheetCloseKey), findsOneWidget);
    expect(find.text('取消'), findsNothing);
    expect(find.text('修饰重置'), findsOneWidget);

    await tester.tap(find.text('Q'));
    await tester.pumpAndSettle();
    expect(box.done, isTrue);
    expect(box.value?.keys, ['q']);
  });

  testWidgets('历史抽屉：标题历史输入，点记录返回文本；✕ 返回 null；清空回调生效', (tester) async {
    final box = await _open<String>(
      tester,
      (ctx) => showRtHistorySheet(
        context: ctx,
        history: const ['第一条', '第二条'],
        onClear: () async {},
      ),
    );
    expect(find.text('历史输入'), findsOneWidget);
    expect(find.byKey(kIosSheetCloseKey), findsOneWidget);
    expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);
    await tester.tap(find.text('第一条'));
    await tester.pumpAndSettle();
    expect(box.value, '第一条');

    final box2 = await _open<String>(
      tester,
      (ctx) => showRtHistorySheet(
        context: ctx,
        history: const ['旧记录'],
        onClear: () async {},
      ),
    );
    await tester.tap(find.byKey(kIosSheetCloseKey));
    await tester.pumpAndSettle();
    expect(box2.done, isTrue);
    expect(box2.value, isNull);

    var cleared = 0;
    final box3 = await _open<String>(
      tester,
      (ctx) => showRtHistorySheet(
        context: ctx,
        history: const ['旧记录'],
        onClear: () async => cleared++,
      ),
    );
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(cleared, 1);
    expect(box3.done, isTrue);
    expect(box3.value, isNull);
  });
}

// 收展端点越界的位移守卫。
//
// 历史缺陷（任务 #28 反馈）：月历收成单周后继续上拉，外框已停在单行，
// 内部 7 天却「反向追随手势」向下走。根因是 `_sync` 沿用了原型的
// `calendarRubber(-collapse*range)` 并加在 translateY 上——越界量被换算成
// 反向位移。收展是硬边界：越过端点后内容必须停在端点姿态。
//
// 纯物理测试抓不到（问题在 collapse → 位移的映射），直接测网格层的
// Transform 位移。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_month_pane.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_palette.dart';

/// 取网格层的纵向位移（Transform 在 OverflowBox 之上，是收展唯一入口）。
double _gridDy(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find
        .ancestor(
          of: find.byType(OverflowBox),
          matching: find.byType(Transform),
        )
        .first,
  );
  return transform.transform.getTranslation().y;
}

Future<ValueNotifier<double>> _pumpGrid(
  WidgetTester tester, {
  required double collapse,
}) async {
  final notifier = ValueNotifier<double>(collapse);
  addTearDown(notifier.dispose);
  // 12-10 在月网格的第二周（12-01 是周二）：收起态整层上移一行，
  // 位移 = -1 × 52 = -52px，越界方向才有东西可测。
  final selected = DateTime(2026, 12, 10);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Center(
          child: SizedBox(
            width: 390,
            height: 600,
            child: CalendarMonthGridContent(
              month: DateTime(2026, 12, 1),
              selectedDate: selected,
              today: selected,
              markedDates: const <String>{},
              mondayFirst: true,
              palette: CalendarPalette.of(context),
              collapse: collapse,
              collapseListenable: notifier,
              rowHeight: 52,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return notifier;
}

void main() {
  testWidgets('收起后继续上拉（collapse < 0）内容不再位移', (tester) async {
    final notifier = await _pumpGrid(tester, collapse: 0);
    final collapsedDy = _gridDy(tester);
    // 收起态整层上移让选中周贴顶：位移为负（向上），不是 0。
    expect(collapsedDy, lessThan(0));

    // 越过收起端点：位移必须纹丝不动（旧实现会逐帧往下走）。
    notifier.value = -0.25;
    await tester.pump();
    expect(_gridDy(tester), collapsedDy);
    notifier.value = -1.5;
    await tester.pump();
    expect(_gridDy(tester), collapsedDy);

    // 越界时位移绝不能变成正向（向下）——那正是「反向追随」的观感。
    expect(_gridDy(tester), lessThanOrEqualTo(0));
  });

  testWidgets('展开后继续下拉（collapse > 1）内容不再位移', (tester) async {
    final notifier = await _pumpGrid(tester, collapse: 1);
    // 展开态选中周就在首行时位移为 0；否则为负。两种情况都不该被越界推动。
    final expandedDy = _gridDy(tester);

    notifier.value = 1.4;
    await tester.pump();
    expect(_gridDy(tester), expandedDy);
  });

  testWidgets('端点内位移随收展单调变化（未越界时仍跟手）', (tester) async {
    final notifier = await _pumpGrid(tester, collapse: 1);
    final expandedDy = _gridDy(tester);

    notifier.value = 0.5;
    await tester.pump();
    final halfDy = _gridDy(tester);

    notifier.value = 0;
    await tester.pump();
    final collapsedDy = _gridDy(tester);

    // 展开 → 收起：位移从 0 逐步走到 -selT*rowHeight，单调不减（更负）。
    expect(halfDy, lessThanOrEqualTo(expandedDy));
    expect(collapsedDy, lessThanOrEqualTo(halfDy));
  });
}

// fr #33：周视图一天内多个重叠事件时，块体不能溢出到相邻那一天。
//
// 需求原文：「日历存在一些问题，如果日的一天一个时间有四个事件，它在周那个
// 线条显示就会有问题 会溢出当日的那个数轴范围，你自动削减一下吧，呃，就优先
// 显示前三或者前二条，如果空间不够的话 反正不要溢出到其他日上」
//
// 覆盖：
//   · 一天四个同时段事件 → 周视图只画能放下的前几条，多的用「+N」角标提示；
//   · 每个块体的右缘都落在自己那一列内（不越到邻日）；
//   · 块内标题不画到块外（窄块时横向内边距随块宽收）；
//   · 日视图（单列）不削减——那一列有整屏宽，全都画得下。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_palette.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_schedule_panes.dart';

/// 造一个 2026-12-10 的任务。
CalendarTask _task(int id, String title, int hour, int minute) {
  final start = DateTime(2026, 12, 10, hour, minute);
  return CalendarTask(
    id: id,
    title: title,
    start: start,
    end: start.add(const Duration(hours: 1)),
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 1),
  );
}

/// 一周里每天 09:00 起的一组重叠事件。
List<List<CalendarTask>> _weekDays({required int overlapping}) {
  final days = <List<CalendarTask>>[];
  for (var d = 0; d < 7; d++) {
    final list = <CalendarTask>[];
    for (var i = 0; i < overlapping; i++) {
      list.add(
        CalendarTask(
          id: d * 10 + i,
          title: '事件$d-$i',
          start: DateTime(2026, 12, 10 + d, 9),
          end: DateTime(2026, 12, 10 + d, 10),
          createdAt: DateTime(2026, 12, 1),
          updatedAt: DateTime(2026, 12, 1),
        ),
      );
    }
    days.add(list);
  }
  return days;
}

/// 时间轴在 Stack 里的列宽（与 CalendarTimeline 内部算法一致）。
double _columnWidth(double screenWidth, int cols) {
  const labelWidth = 38.0; // kCalendarTimelineGutter
  return (screenWidth - labelWidth) / cols;
}

Future<void> _pumpTimeline(
  WidgetTester tester, {
  required List<List<CalendarTask>> days,
  required Size screen,
}) {
  tester.view.physicalSize = screen;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => CalendarTimeline(
            days: days,
            dayDates: [
              for (var d = 0; d < days.length; d++) DateTime(2026, 12, 10 + d),
            ],
            showNowLine: false,
            palette: CalendarPalette.of(context),
            onToggle: (_) {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('周视图重叠事件不越列', () {
    testWidgets('一天四个同时段事件：只画放得下的几条，其余记「+N」，不越到邻日', (tester) async {
      const screen = Size(412, 915);
      await _pumpTimeline(
        tester,
        days: _weekDays(overlapping: 4),
        screen: screen,
      );
      await tester.pumpAndSettle();

      final colWidth = _columnWidth(screen.width, 7);
      // 第一天的列占 [38, 38+colWidth)。
      final colLeft = 38.0;
      final colRight = colLeft + colWidth;

      final blocks = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byType(CalendarTimeline),
              matching: find.byType(Container),
            ),
          )
          .toList();
      expect(blocks, isNotEmpty);

      // 事件块：带描边（BoxDecoration + border）的那种。
      final eventRects = <Rect>[];
      for (final text in ['事件0-0', '事件0-1', '事件0-2', '事件0-3']) {
        final finder = find.text(text);
        if (finder.evaluate().isEmpty) continue;
        final rect = tester.getRect(finder);
        eventRects.add(rect);
        expect(
          rect.right,
          lessThanOrEqualTo(colRight + 0.5),
          reason: '$text 的块体越到了相邻那一天（右缘 $rect.right > 列右缘 $colRight）',
        );
        expect(
          rect.left,
          greaterThanOrEqualTo(colLeft - 0.5),
          reason: '$text 的块体越到了左边（时间刻度那一侧）',
        );
      }

      // 四个事件不可能都在 412px 宽的一周里画出：至少有一条被削减，
      // 并以「+N」角标提示。
      expect(
        eventRects.length,
        lessThan(4),
        reason: '一周七列、每列只有 ~53px 宽，四个同时段事件必须削减',
      );
      // 412px 上每列放不下三条（每条至少要 20px 才放得下一行标题），
      // 按用户口径退到前二条，剩下两条用「+2」提示。
      expect(eventRects, hasLength(2), reason: '窄屏周视图退到前二条');
      expect(find.text('+2'), findsNWidgets(7), reason: '七天各一个「+2」角标');
    });

    testWidgets('一周里每列各自独立：只有事件多的那天出现「+N」', (tester) async {
      const screen = Size(412, 915);
      final days = _weekDays(overlapping: 1);
      // 只给第一天塞四个同时段事件。
      days[0] = _weekDays(overlapping: 4)[0];

      await _pumpTimeline(tester, days: days, screen: screen);
      await tester.pumpAndSettle();

      expect(find.text('+2'), findsOneWidget);
      // 其余六天各一条事件，照常画出来。
      expect(find.text('事件1-0'), findsOneWidget);
      expect(find.text('事件6-0'), findsOneWidget);
    });

    testWidgets('窄块时标题不画到块外（横向内边距随块宽收）', (tester) async {
      const screen = Size(412, 915);
      await _pumpTimeline(
        tester,
        days: _weekDays(overlapping: 4),
        screen: screen,
      );
      await tester.pumpAndSettle();

      final title = find.text('事件0-0');
      expect(title, findsOneWidget);
      final titleRect = tester.getRect(title);
      final blockRect = tester.getRect(
        find.ancestor(of: title, matching: find.byType(Container)).first,
      );
      expect(
        titleRect.right,
        lessThanOrEqualTo(blockRect.right + 0.5),
        reason: '标题画出了自己那块（标题右缘 ${titleRect.right} > 块右缘 ${blockRect.right}）',
      );
    });

    testWidgets('「+N」角标不压住块体（落在簇下方，不盖标题也不盖拖拽手柄）', (tester) async {
      const screen = Size(412, 915);
      await _pumpTimeline(
        tester,
        days: _weekDays(overlapping: 4),
        screen: screen,
      );
      await tester.pumpAndSettle();

      final badgeRect = tester.getRect(find.text('+2').first);
      final titleRect = tester.getRect(find.text('事件0-0'));
      expect(badgeRect.overlaps(titleRect), isFalse, reason: '角标盖住了块体标题');

      // 角标也不能盖住下边缘的拖拽圆点（那一列看着就没有拖拽点了）。
      final handle = find.byKey(const ValueKey('timeline-resize-end-10'));
      if (handle.evaluate().isNotEmpty) {
        expect(
          badgeRect.overlaps(tester.getRect(handle)),
          isFalse,
          reason: '角标盖住了下边缘拖拽手柄',
        );
      }
    });
  });

  group('泳道削减', () {
    test('簇内泳道数超上限：超出的事件被削减，簇内泳道连续不跳号', () {
      final tasks = [for (var i = 0; i < 4; i++) _task(i, 'E$i', 9, i * 5)];
      final clusters = CalendarTimeline.layoutTimelineClusters(
        tasks,
        maxLanes: 2,
      );
      expect(clusters, hasLength(1));
      final cluster = clusters.single;
      expect(cluster.laneCount, 2, reason: '削减后簇内只用两条泳道');
      expect(cluster.lanes, hasLength(2));
      expect(cluster.hidden, 2, reason: '被削减的两条要记数（界面上显示「+N」）');
      expect(cluster.lanes.map((l) => l.lane), [
        0,
        1,
      ], reason: '泳道号必须连续（0、1），不能跳号——否则块体会错位');
      // 被削减的一定是开始更晚的那两条（先显示先开始的）。
      expect(
        cluster.lanes.first.task.start.isBefore(_task(1, '', 9, 5).start),
        isTrue,
      );
    });

    test('不设上限时全部事件都画出来（单列日视图口径不变）', () {
      final tasks = [for (var i = 0; i < 4; i++) _task(i, 'E$i', 9, i * 5)];
      final clusters = CalendarTimeline.layoutTimelineClusters(tasks);
      expect(clusters.single.laneCount, 4);
      expect(clusters.single.hidden, 0);
      expect(clusters.single.lanes, hasLength(4));
    });

    test('上限够大时不削减', () {
      final tasks = [for (var i = 0; i < 3; i++) _task(i, 'E$i', 9, i * 5)];
      final cluster = CalendarTimeline.layoutTimelineClusters(
        tasks,
        maxLanes: 3,
      ).single;
      expect(cluster.hidden, 0);
      expect(cluster.lanes, hasLength(3));
    });

    test('不同时段的事件各占各的簇，互不影响', () {
      final tasks = [
        _task(1, '早上', 9, 0),
        _task(2, '中午', 12, 0),
        _task(3, '晚上', 20, 0),
      ];
      final clusters = CalendarTimeline.layoutTimelineClusters(tasks);
      expect(clusters, hasLength(3));
      expect(clusters.every((c) => c.hidden == 0), isTrue);
      expect(clusters.every((c) => c.laneCount == 1), isTrue);
    });
  });
}

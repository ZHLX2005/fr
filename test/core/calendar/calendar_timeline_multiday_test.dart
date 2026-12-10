// 时间轴跨天事件的渲染守卫。
//
// 历史缺陷：周视图里同一条跨天任务会在 7 列各出现一次，而事件块 key
// 只用 task.id —— Stack 里撞 key，debug 直接断言失败；且块体几何用
// 「hour - 6」硬算，次日 00:00 会被当成当天 00:00，中段整天的事件
// 算出 bottom <= top 后整条消失。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_palette.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_schedule_panes.dart';

CalendarTask _task({
  required int id,
  required String title,
  required DateTime start,
  DateTime? end,
}) {
  final now = DateTime(2026, 12, 10);
  return CalendarTask(
    id: id,
    title: title,
    start: start,
    end: end,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _timeline({
  required List<List<CalendarTask>> days,
  required List<DateTime> dayDates,
}) {
  return MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: CalendarTimeline(
          days: days,
          dayDates: dayDates,
          showNowLine: false,
          palette: CalendarPalette.of(context),
          onToggle: (_) {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('同一条跨天任务出现在多列时 key 不冲突', (tester) async {
    final day1 = DateTime(2026, 12, 10);
    final day2 = DateTime(2026, 12, 11);
    // 12-10 09:00 → 12-12 18:00：三列都会出现。
    final task = _task(
      id: 7,
      title: '出差',
      start: DateTime(2026, 12, 10, 9),
      end: DateTime(2026, 12, 12, 18),
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _timeline(
        days: [
          [task],
          [task],
          [task],
        ],
        dayDates: [day1, day2, day2.add(const Duration(days: 1))],
      ),
    );
    // 撞 key 会在 build 期抛断言；能正常渲染 + 三块都在即通过。
    expect(tester.takeException(), isNull);
    expect(find.text('出差'), findsNWidgets(3));
  });

  testWidgets('跨零点任务按天裁剪，次日落在网格内的那一段仍要画', (tester) async {
    final day1 = DateTime(2026, 12, 10);
    final day2 = DateTime(2026, 12, 11);
    // 12-10 22:00 → 12-11 07:30。网格从 06:00 起，次日那列要画
    // 06:00–07:30 这一段（旧实现取 hour=7 → 也画得出来；但 00:00–06:00
    // 的段会算出负 top）。这里同时验证两件事：次日不丢、当天不越顶。
    final task = _task(
      id: 9,
      title: '夜间发布',
      start: DateTime(2026, 12, 10, 22),
      end: DateTime(2026, 12, 11, 7, 30),
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _timeline(
        days: [
          [task],
          [task],
        ],
        dayDates: [day1, day2],
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('夜间发布'), findsNWidgets(2));
  });

  testWidgets('跨零点但次日落在网格之前的段不画（06:00 前）', (tester) async {
    final day1 = DateTime(2026, 12, 10);
    final day2 = DateTime(2026, 12, 11);
    final task = _task(
      id: 11,
      title: '凌晨维护',
      start: DateTime(2026, 12, 10, 23),
      end: DateTime(2026, 12, 11, 1, 30),
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _timeline(
        days: [
          [task],
          [task],
        ],
        dayDates: [day1, day2],
      ),
    );
    expect(tester.takeException(), isNull);
    // 当天 23:00 起的一段可见；次日 00:00–01:30 在 06:00 网格之上，
    // 不能画（也不能因为负 top 把块甩到网格外）。
    expect(find.text('凌晨维护'), findsOneWidget);
  });

  testWidgets('全天任务不进时间轴', (tester) async {
    final day1 = DateTime(2026, 12, 10);
    final task = CalendarTask(
      id: 3,
      title: '全天事件',
      start: day1,
      end: day1.add(const Duration(days: 1)),
      allDay: true,
      createdAt: day1,
      updatedAt: day1,
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _timeline(days: [[task]], dayDates: [day1]),
    );
    expect(find.text('全天事件'), findsNothing);
  });
}

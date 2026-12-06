// 年视图的数据接线守卫。
//
// 历史缺陷：年页的 12 张迷你月卡与「全年 N 天有安排」直接复用了月网格
// 那 42 天的标记集，导致除当前月以外的 11 张卡全是空点；跨年翻月后
// `_year` 也不跟着走。这里验证：
//   1. 年视图拿到的是整年标记（taskDateKeysBetween 全年区间）；
//   2. 月视图翻到次年 1 月后，年视图年份同步前进。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_date_utils.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_page.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_year_pane.dart';
import 'package:xiaodouzi_fr/core/storage/calendar_store.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_providers.dart';

class _Repo implements CalendarTaskRepository {
  _Repo(this.tasks);

  final List<CalendarTask> tasks;

  @override
  Future<List<CalendarTask>> tasksOnDay(
    DateTime day, {
    bool includeCompleted = true,
  }) async {
    final start = calendarDayStart(day);
    final end = calendarDayEnd(day);
    return tasks.where((t) {
      if (!includeCompleted && t.completed) return false;
      return t.start.isBefore(end) && (t.end?.isAfter(start) ?? true);
    }).toList();
  }

  @override
  Future<Set<String>> taskDateKeysBetween(
    DateTime start,
    DateTime end, {
    bool includeCompleted = true,
  }) async {
    final keys = <String>{};
    for (final task in tasks) {
      if (!includeCompleted && task.completed) continue;
      final day = calendarDateOnly(task.start);
      // 测试数据都是单天任务；区间按接口语义 [start, end] 含首尾两天。
      if (!day.isBefore(calendarDateOnly(start)) &&
          !day.isAfter(calendarDateOnly(end))) {
        keys.add(calendarDateKey(day));
      }
    }
    return keys;
  }

  @override
  Future<CalendarTask> create(CalendarTaskDraft draft) async => tasks.first;

  @override
  Future<void> update(CalendarTask task) async {}

  @override
  Future<void> toggleCompleted(CalendarTask task) async {}

  @override
  Future<void> delete(int id) async {}
}

class _Settings implements KeyValueRepository {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> remove(String key) async {}
}

Future<void> _pump(WidgetTester tester, List<CalendarTask> tasks) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sqliteCalendarRepositoryProvider.overrideWithValue(_Repo(tasks)),
        sqliteSettingsRepositoryProvider.overrideWithValue(_Settings()),
      ],
      child: const MaterialApp(home: CalendarPage(initialTab: 1)),
    ),
  );
  await tester.pumpAndSettle();
}

CalendarTask _task(int id, DateTime start, String title) => CalendarTask(
  id: id,
  title: title,
  start: start,
  end: start.add(const Duration(hours: 1)),
  createdAt: DateTime.now(),
  updatedAt: DateTime.now(),
);

void main() {
  testWidgets('年视图拿到全年标记，而不是当前月 42 天', (tester) async {
    final now = DateTime.now();
    final today = calendarDateOnly(now);
    // 选一个与当前月不同的月份，保证「另一个月」的任务点必须来自全年查询。
    final otherMonth = now.month == 3 ? 7 : 3;
    final otherDay = DateTime(now.year, otherMonth, 15);
    final tasks = [
      _task(1, today.add(const Duration(hours: 9)), '今天'),
      _task(2, otherDay.add(const Duration(hours: 10)), '另一月'),
    ];
    await _pump(tester, tasks);

    final yearPane = tester.widget<CalendarYearPane>(
      find.byType(CalendarYearPane),
    );
    expect(
      yearPane.markedDates,
      contains(calendarDateKey(otherDay)),
      reason: '年视图必须持有当前月之外的日期标记',
    );
    expect(yearPane.markedDates, contains(calendarDateKey(today)));
    expect(find.text('全年 2 天有安排'), findsOneWidget, reason: '年页副标题应按整年标记数统计');
  });

  testWidgets('跨年翻月：年视图年份同步前进', (tester) async {
    final now = DateTime.now();
    await _pump(tester, const []);

    final before = tester
        .widget<CalendarYearPane>(find.byType(CalendarYearPane))
        .year;
    // 翻到次年 1 月需要 12 - 当前月 + 1 次「下一月」。
    final steps = 12 - now.month + 1;
    for (var i = 0; i < steps; i++) {
      await tester.tap(find.byTooltip('下一月'));
      await tester.pumpAndSettle();
    }

    final after = tester
        .widget<CalendarYearPane>(find.byType(CalendarYearPane))
        .year;
    expect(after, before + 1, reason: '翻过 12 月后年视图应切到明年，而不是停在上一年');
  });
}

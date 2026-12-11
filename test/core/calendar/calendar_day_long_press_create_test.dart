// fr #31：日模块时间轴「长按空白处 → 直接新建那个时刻的日程块」。
//
// 需求原文：「然后还有日历功能 长按那个区域就自动触发添加一个待办块的逻辑
// 长按就新建那个地方的日程 对于对于日模块」
//
// 口径：
//   · 只对日模块生效 —— 周页共用 CalendarTimeline，但不传长按回调；
//   · 长按 = 立刻落一条 1 小时日程块（不弹表单），点按仍是「预填表单」；
//   · 时刻换算与点按共用同一套（30 分钟取整，夹在 06:00–23:30）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_page.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_palette.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_schedule_panes.dart';
import 'package:xiaodouzi_fr/core/storage/calendar_store.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_providers.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';

/// 时间轴网格顶部到内容起点的留白（SingleChildScrollView.padding.top）。
const double _kScrollTopPadding = 6;

/// 每小时行高（CalendarTimeline._rowHeight）。
const double _kRowHeight = 52;

Widget _timeline({
  required List<DateTime> dayDates,
  required ValueChanged<DateTime> onCreateAt,
  ValueChanged<DateTime>? onLongPressCreateAt,
}) {
  return MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: CalendarTimeline(
          days: [
            for (var i = 0; i < dayDates.length; i++) const <CalendarTask>[],
          ],
          dayDates: dayDates,
          showNowLine: false,
          palette: CalendarPalette.of(context),
          onToggle: (_) {},
          onCreateAt: onCreateAt,
          onLongPressCreateAt: onLongPressCreateAt,
        ),
      ),
    ),
  );
}

/// 日模块的时间轴（1 列）。周模块那条被平移出屏，整页测试里必须按列数挑。
Finder dayTimeline() => find.byWidgetPredicate(
  (w) => w is CalendarTimeline && w.days.length == 1,
);

/// 时间轴内容区里「第 hour 小时那一行」上部的全局坐标。
Offset _pointAtHour(WidgetTester tester, int hour) {
  final topLeft = tester.getTopLeft(dayTimeline());
  return Offset(
    topLeft.dx + 200,
    topLeft.dy + _kScrollTopPadding + (hour - 6) * _kRowHeight + 10,
  );
}

class _MemoryRepo implements CalendarTaskRepository {
  final List<CalendarTask> tasks = <CalendarTask>[];
  int _nextId = 1;

  @override
  Future<List<CalendarTask>> tasksOnDay(
    DateTime day, {
    bool includeCompleted = true,
  }) async {
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    return tasks
        .where((t) => !t.start.isBefore(start) && t.start.isBefore(end))
        .toList();
  }

  @override
  Future<Set<String>> taskDateKeysBetween(
    DateTime start,
    DateTime end, {
    bool includeCompleted = true,
  }) async => {};

  @override
  Future<CalendarTask> create(CalendarTaskDraft draft) async {
    final now = DateTime.now();
    final task = CalendarTask(
      id: _nextId++,
      title: draft.title,
      notes: draft.notes,
      start: draft.start,
      end: draft.end,
      allDay: draft.allDay,
      createdAt: now,
      updatedAt: now,
    );
    tasks.add(task);
    return task;
  }

  @override
  Future<void> update(CalendarTask task) async {}

  @override
  Future<void> toggleCompleted(CalendarTask task) async {}

  @override
  Future<void> delete(int id) async {}
}

class _FakeSettings implements KeyValueRepository {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> remove(String key) async {}
}

Future<_MemoryRepo> _pumpDayPage(WidgetTester tester) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final repo = _MemoryRepo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sqliteCalendarRepositoryProvider.overrideWithValue(repo),
        sqliteSettingsRepositoryProvider.overrideWithValue(_FakeSettings()),
      ],
      child: const MaterialApp(home: CalendarPage(initialTab: 3)),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  group('CalendarTimeline 长按空白', () {
    testWidgets('长按返回长按时刻（30 分钟取整），点按不受影响', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final taps = <DateTime>[];
      final longPresses = <DateTime>[];
      final day = DateTime(2026, 12, 10);
      await tester.pumpWidget(
        _timeline(
          dayDates: [day],
          onCreateAt: taps.add,
          onLongPressCreateAt: longPresses.add,
        ),
      );

      // 14 点那一行：长按 → 14:00。
      await tester.longPressAt(_pointAtHour(tester, 14));
      await tester.pump();
      expect(longPresses, hasLength(1));
      expect(longPresses.single, DateTime(2026, 12, 10, 14));
      // 长按已经消费了这次手势，不应再触发点按。
      expect(taps, isEmpty);

      // 点按仍走原来的回调。
      await tester.tapAt(_pointAtHour(tester, 9));
      await tester.pump();
      expect(taps, hasLength(1));
      expect(taps.single, DateTime(2026, 12, 10, 9));
      expect(longPresses, hasLength(1));
    });

    testWidgets('最底一行后半小时 → 23:30；刻度栏上不触发', (tester) async {
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final longPresses = <DateTime>[];
      await tester.pumpWidget(
        _timeline(
          dayDates: [DateTime(2026, 12, 10)],
          onCreateAt: (_) {},
          onLongPressCreateAt: longPresses.add,
        ),
      );

      // 23:00 行的后半小时（23:35 处）→ 取整到 23:30，也就是新建时刻的上限。
      // 视口给到 1600 高，整条时间轴（18 行 × 52 + 顶部留白）都在屏内，
      // 不用滚动就能点到最底一行。
      final topLeft = tester.getTopLeft(find.byType(CalendarTimeline));
      await tester.longPressAt(
        Offset(
          topLeft.dx + 200,
          topLeft.dy + _kScrollTopPadding + 17 * _kRowHeight + _kRowHeight / 2 + 5,
        ),
      );
      await tester.pump();
      expect(longPresses, hasLength(1));
      expect(longPresses.single, DateTime(2026, 12, 10, 23, 30));

      // 左侧刻度栏（HH:00 标签区）不是新建热区。
      await tester.longPressAt(
        Offset(
          topLeft.dx + 10,
          topLeft.dy + _kScrollTopPadding + 2 * _kRowHeight + 5,
        ),
      );
      await tester.pump();
      expect(longPresses, hasLength(1), reason: '刻度栏上长按不应新建');
    });

    testWidgets('不传长按回调时：长按不新建，只退化成原来的点按', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final taps = <DateTime>[];
      await tester.pumpWidget(
        _timeline(
          dayDates: [DateTime(2026, 12, 10)],
          onCreateAt: taps.add,
        ),
      );
      await tester.longPressAt(_pointAtHour(tester, 11));
      await tester.pump();
      expect(tester.takeException(), isNull);
      // 没有长按识别器：按住再松手只会被点按识别器认领 —— 周模块保持
      // 「点空白 → 预填表单」的旧行为，不会凭空多出日程。
      expect(taps, hasLength(1));
      expect(taps.single, DateTime(2026, 12, 10, 11));
    });
  });

  group('日历页日模块', () {
    testWidgets('只有日模块接了长按新建，周模块没有', (tester) async {
      await _pumpDayPage(tester);

      final timelines = tester
          .widgetList<CalendarTimeline>(find.byType(CalendarTimeline))
          .toList();
      final day = timelines.where((w) => w.days.length == 1).toList();
      final week = timelines.where((w) => w.days.length == 7).toList();
      expect(day, hasLength(1));
      expect(week, hasLength(1));
      expect(day.single.onLongPressCreateAt, isNotNull);
      expect(week.single.onLongPressCreateAt, isNull);
    });

    testWidgets('长按空白：立刻落一条 1 小时日程块，不弹表单', (tester) async {
      final repo = await _pumpDayPage(tester);

      await tester.longPressAt(_pointAtHour(tester, 14));
      await tester.pumpAndSettle();

      expect(repo.tasks, hasLength(1));
      final created = repo.tasks.single;
      final now = DateTime.now();
      expect(created.start, DateTime(now.year, now.month, now.day, 14));
      expect(created.end, created.start.add(const Duration(hours: 1)));
      // 仓储层拒绝空标题：长按落的是带默认标题的块，建完点块即可改名。
      expect(created.title, '新建日程');
      // 不弹表单：抽屉的确认钮不在树上。
      expect(find.byKey(kIosSheetConfirmKey), findsNothing);
      // 有可见反馈。
      expect(find.textContaining('已添加'), findsOneWidget);

      // 让 toast 的延时移除计时器走完。
      await tester.pump(const Duration(seconds: 3));
    });
  });
}

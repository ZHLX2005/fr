// #82 第 5 轮反馈：周/日时间轴新建交互统一为一条链。
//
// 第 5 轮口径：「当前操作有很多重复、冲突的操作，梳理和任务添加修改相关
// 的所有 uiux，制定一套合理的uiux」。新建收敛为唯一入口链：
//   点空白 → 落「+ 新建日程」草稿条 → 点草稿条 → 新建表单（预填起止）
// 周/日两页行为完全一致；旧日页独有的「长按空白直接落块」已移除——
// 它与草稿条链重复（同一个空白区两种新建手势），且周页没有、两页不一致。
// 长按保留给任务块（悬浮菜单），空白区长按不再有任何新建行为。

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
  required void Function(DateTime start, DateTime end) onCreateAt,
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

Future<_MemoryRepo> _pumpDayPage(WidgetTester tester, {int initialTab = 3}) async {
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
      child: MaterialApp(home: CalendarPage(initialTab: initialTab)),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  group('CalendarTimeline 新建链（点空白 → 草稿条 → 表单）', () {
    testWidgets('点空白落草稿条不回调；点草稿条才以草稿条起止回调（默认 1 小时）', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final creates = <(DateTime, DateTime)>[];
      final day = DateTime(2026, 12, 10);
      await tester.pumpWidget(
        _timeline(dayDates: [day], onCreateAt: (start, end) => creates.add((start, end))),
      );

      // 点按：只落草稿条，不回调（第 3 轮反馈「点击不要立刻出现新建面板」）。
      await tester.tapAt(_pointAtHour(tester, 9));
      await tester.pump();
      expect(creates, isEmpty);
      expect(find.byKey(const ValueKey('timeline-draft')), findsOneWidget);

      // 点草稿条：以草稿条起止回调（默认 1 小时）。
      await tester.tap(find.byKey(const ValueKey('timeline-draft')));
      await tester.pump();
      expect(creates, hasLength(1));
      expect(creates.single.$1, DateTime(2026, 12, 10, 9));
      expect(creates.single.$2, DateTime(2026, 12, 10, 10));
      // 回调后草稿条消失。
      expect(find.byKey(const ValueKey('timeline-draft')), findsNothing);
    });

    testWidgets('长按空白不再直接落块：退化为同一条点按链，不凭空建日程（第 5 轮移除）', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final creates = <(DateTime, DateTime)>[];
      await tester.pumpWidget(
        _timeline(dayDates: [DateTime(2026, 12, 10)], onCreateAt: (s, e) => creates.add((s, e))),
      );

      await tester.longPressAt(_pointAtHour(tester, 14));
      await tester.pump();
      expect(tester.takeException(), isNull);
      // 长按新建的处理器已移除：按住再松手被点按识别器认领（Flutter 的
      // 点按没有最长按住时限），退化为同一条「落草稿条」链——不凭空建
      // 任务、不弹表单。任何按住空白的手势都收敛到同一条新建链。
      expect(creates, isEmpty);
      expect(find.byKey(const ValueKey('timeline-draft')), findsOneWidget);
    });

    testWidgets('点空白落草稿条：再次点别处把草稿条挪过去', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _timeline(
          dayDates: [DateTime(2026, 12, 10)],
          onCreateAt: (_, _) {},
        ),
      );

      await tester.tapAt(_pointAtHour(tester, 9));
      await tester.pump();
      expect(find.text('新建日程'), findsOneWidget);

      await tester.tapAt(_pointAtHour(tester, 15));
      await tester.pump();
      expect(find.text('新建日程'), findsOneWidget);
    });

    testWidgets('最底一行点按 → 取整 23:30 封顶；刻度栏上不触发', (tester) async {
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _timeline(
          dayDates: [DateTime(2026, 12, 10)],
          onCreateAt: (_, _) {},
        ),
      );

      // 23:00 行的后半小时（23:35 处）→ 取整到 23:30，也就是新建时刻的上限。
      // 视口给到 1600 高，整条时间轴（18 行 × 52 + 顶部留白）都在屏内，
      // 不用滚动就能点到最底一行。
      final topLeft = tester.getTopLeft(find.byType(CalendarTimeline));
      await tester.tapAt(
        Offset(
          topLeft.dx + 200,
          topLeft.dy + _kScrollTopPadding + 17 * _kRowHeight + _kRowHeight / 2 + 5,
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('timeline-draft')), findsOneWidget);
      // 草稿条贴到网格底为止：结束时刻不越过 24:00。
      final draftRect = tester.getRect(
        find.byKey(const ValueKey('timeline-draft')),
      );
      final gridBottom =
          topLeft.dy + _kScrollTopPadding + 18 * _kRowHeight;
      expect(draftRect.bottom, lessThanOrEqualTo(gridBottom + 0.5));

      // 左侧刻度栏（HH:00 标签区）不是新建热区：点它不落草稿条。
      await tester.tapAt(
        Offset(
          topLeft.dx + 10,
          topLeft.dy + _kScrollTopPadding + 2 * _kRowHeight + 5,
        ),
      );
      await tester.pump();
      // 上一条草稿条仍在原位（刻度栏点按被忽略）。
      expect(find.byKey(const ValueKey('timeline-draft')), findsOneWidget);
    });
  });

  group('日历页周/日模块交互一致', () {
    testWidgets('周/日两页都只接「点空白 → 草稿条」，都没有长按新建回调', (tester) async {
      await _pumpDayPage(tester, initialTab: 2);

      final timelines = tester
          .widgetList<CalendarTimeline>(find.byType(CalendarTimeline))
          .toList();
      // 周页在屏内的时间轴（7 列）。
      final week = timelines.where((w) => w.days.length == 7).toList();
      expect(week, hasLength(1));
      expect(week.single.onCreateAt, isNotNull);
      // CalendarTimeline 已没有长按新建参数（编译期保证）。
    });

    testWidgets('日页：长按空白不再凭空建任务（旧行为已移除）', (tester) async {
      final repo = await _pumpDayPage(tester);

      await tester.longPressAt(_pointAtHour(tester, 14));
      await tester.pumpAndSettle();

      expect(repo.tasks, isEmpty);
      expect(find.byKey(kIosSheetConfirmKey), findsNothing);
      expect(find.textContaining('已添加'), findsNothing);

      // 让 toast 的延时移除计时器走完。
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('日页：点空白先落草稿条不弹表单，点草稿条才弹新建面板', (tester) async {
      await _pumpDayPage(tester);

      // 点空白 → 草稿条出现，新建面板不出现。
      await tester.tapAt(_pointAtHour(tester, 9));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: dayTimeline(),
          matching: find.text('新建日程'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(kIosSheetConfirmKey), findsNothing);

      // 点草稿条 → 新建面板打开（预填起止），草稿条消失。
      await tester.tap(
        find.descendant(
          of: dayTimeline(),
          matching: find.byKey(const ValueKey('timeline-draft')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);
      expect(
        find.descendant(
          of: dayTimeline(),
          matching: find.text('新建日程'),
        ),
        findsNothing,
      );

      // 关闭表单（点 ✕），不产生任务。
      await tester.tap(find.byKey(kIosSheetCloseKey));
      await tester.pumpAndSettle();
      expect(find.byKey(kIosSheetConfirmKey), findsNothing);
    });
  });
}

// 月面板输入框与新建入口的守卫。
//
// 历史缺陷（已随功能移除而消解）：日面板曾有「快速添加」输入框，键盘弹起
// 时月历卡片固定高度会把面板挤到几十像素（实测 RenderFlex overflow 59px）。
// 第 6 轮反馈「月底部的添加任务到…说明与新建按钮删除」把快速添加行整行
// 移除——面板内不再有输入框，键盘让位分支也随之删除。这里守卫两件事：
//   · 面板中确实没有输入框（防止快速添加悄悄回流）；
//   · 新建入口收敛在「＋」FAB：表单提交有可见反馈。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_month_pane.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_page.dart';
import 'package:xiaodouzi_fr/core/storage/calendar_store.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_providers.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';
import 'package:xiaodouzi_fr/core/ui/global/sheet/main.dart';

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

Future<_MemoryRepo> _pump(WidgetTester tester) async {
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
      child: const MaterialApp(home: CalendarPage(initialTab: 1)),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  testWidgets('月面板无输入框（第 6 轮删快速添加行），键盘弹起不溢出', (tester) async {
    await _pump(tester);

    // 快速添加行已删：面板中不应再有 TextField。
    expect(
      find.descendant(
        of: find.byType(CalendarMonthPane),
        matching: find.byType(TextField),
      ),
      findsNothing,
      reason: '第 6 轮反馈已移除快速添加行，面板不应有输入框',
    );

    // 键盘弹起（面板内已无输入框，不应有任何布局异常）。
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(
      tester.takeException(),
      isNull,
      reason: '键盘弹起后不得 RenderFlex overflow',
    );
  });

  testWidgets('FAB 新建：表单提交后有 toast 反馈', (tester) async {
    final repo = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('calendar.fab.add')));
    await tester.pumpAndSettle();

    final sheetField = find
        .descendant(
          of: find.byType(BaseSheetScaffold),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(sheetField, '整理会议记录');
    await tester.pump();
    await tester.tap(find.byKey(kIosSheetConfirmKey));
    await tester.pumpAndSettle();

    expect(repo.tasks, hasLength(1));
    expect(repo.tasks.single.title, '整理会议记录');
    expect(
      find.textContaining('已添加'),
      findsOneWidget,
      reason: '新建成功后要有可见反馈，不能静默关闭表单',
    );
    await tester.pump(const Duration(seconds: 3));
  });
}

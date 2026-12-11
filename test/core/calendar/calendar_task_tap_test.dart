import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_page.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_task_list.dart';
import 'package:xiaodouzi_fr/core/storage/calendar_store.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_providers.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';
import 'package:xiaodouzi_fr/core/ui/global/sheet/main.dart';

/// 任务行点击语义回归（#51「任务点击就会消失」）：
///
///   · 点任务行 = 打开编辑表单（预填标题），任务绝不因点击而消失；
///   · 点左侧勾选圆点 = 切换完成态，任务仍在列表中（划线显示）；
///   · 编辑保存后回写仓储并刷新列表。
class _FakeRepo implements CalendarTaskRepository {
  _FakeRepo() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _tasks = [
      CalendarTask(
        id: 1,
        title: '晨会',
        start: today.add(const Duration(hours: 9)),
        end: today.add(const Duration(hours: 10)),
        createdAt: now,
        updatedAt: now,
      ),
    ];
    _nextId = 2;
  }

  late List<CalendarTask> _tasks;
  int _nextId = 2;

  @override
  Future<List<CalendarTask>> tasksOnDay(
    DateTime day, {
    bool includeCompleted = true,
  }) async {
    final dayOnly = DateTime(day.year, day.month, day.day);
    final tomorrow = dayOnly.add(const Duration(days: 1));
    return _tasks
        .where((t) => !t.start.isBefore(dayOnly) && t.start.isBefore(tomorrow))
        .where((t) => includeCompleted || !t.completed)
        .toList();
  }

  @override
  Future<Set<String>> taskDateKeysBetween(
    DateTime start,
    DateTime end, {
    bool includeCompleted = true,
  }) async {
    return {
      for (final t in _tasks)
        if (includeCompleted || !t.completed)
          '${t.start.year}-${t.start.month.toString().padLeft(2, '0')}-${t.start.day.toString().padLeft(2, '0')}',
    };
  }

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
      priority: draft.priority,
      colorValue: draft.colorValue,
      createdAt: now,
      updatedAt: now,
    );
    _tasks = [..._tasks, task];
    return task;
  }

  @override
  Future<void> update(CalendarTask task) async {
    _tasks = [for (final t in _tasks) t.id == task.id ? task : t];
  }

  @override
  Future<void> toggleCompleted(CalendarTask task) async {
    final updated = task.copyWith(
      completedAt: task.completed ? null : DateTime.now(),
      clearCompletedAt: task.completed,
      updatedAt: DateTime.now(),
    );
    await update(updated);
  }

  @override
  Future<void> delete(int id) async {
    _tasks = [for (final t in _tasks) if (t.id != id) t];
  }
}

class _FakeSettings implements KeyValueRepository {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> remove(String key) async {}
}

Future<_FakeRepo> _pumpCalendar(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final repo = _FakeRepo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sqliteCalendarRepositoryProvider.overrideWithValue(repo),
        sqliteSettingsRepositoryProvider.overrideWithValue(_FakeSettings()),
      ],
      child: MaterialApp(home: CalendarPage(initialTab: 1)),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  // 月格 chip 与日程栏会重复渲染任务标题，所有定位收敛到任务列表内部。
  Finder rowTitle() => find.descendant(
    of: find.byType(CalendarTaskList),
    matching: find.text('晨会'),
  );

  testWidgets('点任务行：打开编辑表单，任务不消失', (tester) async {
    await _pumpCalendar(tester);


    expect(find.byType(CalendarTaskList), findsOneWidget);
    expect(rowTitle(), findsOneWidget);

    // 点任务行（点标题文本）。
    await tester.tap(rowTitle());
    await tester.pumpAndSettle();

    // 任务仍在列表 + 编辑表单已打开（标题预填）。
    expect(rowTitle(), findsOneWidget);
    expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);

    // 关闭表单（点遮罩取消），任务依然在场。
    await tester.tapAt(const Offset(400, 30));
    await tester.pumpAndSettle();
    expect(find.byKey(kIosSheetConfirmKey), findsNothing);
    expect(rowTitle(), findsOneWidget);
  });

  testWidgets('点勾选圆点：切换完成态，任务仍在列表（划线）', (tester) async {
    await _pumpCalendar(tester);

    // 勾选只由行首圆点承担（key: task-chk-<id>）。
    await tester.tap(find.byKey(const ValueKey('task-chk-1')));
    await tester.pumpAndSettle();

    // 任务没有被「点击消失」：文本仍渲染（划线样式由渲染层决定）。
    expect(rowTitle(), findsOneWidget);
  });

  testWidgets('编辑保存：改标题后列表同步更新', (tester) async {
    final repo = await _pumpCalendar(tester);

    await tester.tap(rowTitle());
    await tester.pumpAndSettle();

    // 表单内有多个 TextField（页面背后也有输入框），收敛到弹层骨架内定位标题。
    await tester.enterText(
      find
          .descendant(
            of: find.byType(BaseSheetScaffold),
            matching: find.byType(TextField),
          )
          .first,
      '晨会（改）',
    );
    await tester.pump();
    await tester.tap(find.byKey(kIosSheetConfirmKey));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(CalendarTaskList),
        matching: find.text('晨会（改）'),
      ),
      findsOneWidget,
    );
    expect(rowTitle(), findsNothing);
    // 回写仓储：update 收到的任务标题已更新且保留原 id / 完成态。
    final saved = await repo.tasksOnDay(DateTime.now());
    expect(saved.first.title, '晨会（改）');
    expect(saved.first.id, 1);
  });
}

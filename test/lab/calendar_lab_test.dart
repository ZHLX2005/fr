// 日历调试台：假数据仓储语义 + 页面可渲染（浏览器调试台的回归守卫）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/calendar/domain/calendar_date_utils.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_page.dart';
import 'package:xiaodouzi_fr/dev/calendar_lab/calendar_lab_app.dart';
import 'package:xiaodouzi_fr/dev/calendar_lab/calendar_lab_repository.dart';

void main() {
  group('内存仓储语义对齐 SQLite', () {
    final today = DateTime(2026, 12, 10);
    late CalendarLabRepository repo;

    setUp(() => repo = CalendarLabRepository(today: today));

    test('tasksOnDay：全天优先 → 未完成优先 → 开始时间', () async {
      final tasks = await repo.tasksOnDay(today);
      expect(tasks, isNotEmpty);
      expect(tasks.first.allDay, isTrue, reason: '全天任务必须排最前');
      final timed = tasks.where((t) => !t.allDay).toList();
      for (var i = 1; i < timed.length; i++) {
        final prev = timed[i - 1];
        final cur = timed[i];
        if (prev.completed != cur.completed) {
          expect(prev.completed, isFalse, reason: '未完成必须排在已完成之前');
        } else {
          expect(prev.start.isAfter(cur.start), isFalse);
        }
      }
    });

    test('tasksOnDay：跨天任务在覆盖到的每一天都出现', () async {
      final tomorrow = today.add(const Duration(days: 1));
      final todayTasks = await repo.tasksOnDay(today);
      final tomorrowTasks = await repo.tasksOnDay(tomorrow);
      final multi = todayTasks.where((t) => t.title == '出差 · 上海');
      expect(multi, hasLength(1));
      expect(
        tomorrowTasks.any((t) => t.title == '出差 · 上海'),
        isTrue,
        reason: '跨天任务必须出现在第二天',
      );
    });

    test('taskDateKeysBetween：end 含当天（与 SQLite 实现同口径）', () async {
      final keys = await repo.taskDateKeysBetween(today, today);
      expect(keys, contains(calendarDateKey(today)));
      expect(keys, isNot(contains(calendarDateKey(today.add(const Duration(days: 1))))));
    });

    test('create / update / toggleCompleted / delete 都是真写入', () async {
      final before = (await repo.tasksOnDay(today)).length;
      final created = await repo.create(
        CalendarTaskDraft(
          title: '  调试新增  ',
          start: DateTime(2026, 12, 10, 15, 0),
          end: DateTime(2026, 12, 10, 16, 0),
        ),
      );
      expect(created.title, '调试新增', reason: '标题要 trim');
      expect((await repo.tasksOnDay(today)).length, before + 1);

      await repo.update(created.copyWith(title: '改过名'));
      final updated = (await repo.tasksOnDay(today))
          .firstWhere((t) => t.id == created.id);
      expect(updated.title, '改过名');

      await repo.toggleCompleted(updated);
      final toggled = (await repo.tasksOnDay(today))
          .firstWhere((t) => t.id == created.id);
      expect(toggled.completed, isTrue);

      await repo.delete(created.id);
      expect(
        (await repo.tasksOnDay(today)).any((t) => t.id == created.id),
        isFalse,
      );
    });

    test('includeCompleted=false 过滤已完成', () async {
      final all = await repo.tasksOnDay(today);
      final open = await repo.tasksOnDay(today, includeCompleted: false);
      expect(open.length, lessThan(all.length));
      expect(open.any((t) => t.completed), isFalse);
    });
  });

  testWidgets('调试台能渲染正式 CalendarPage（周页）', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CalendarLabApp());
    await tester.pumpAndSettle();

    expect(find.byType(CalendarPage), findsOneWidget);
    expect(find.text('茶禅日历'), findsOneWidget);
  });
}

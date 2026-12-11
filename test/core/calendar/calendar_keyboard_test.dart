// 日面板「快速添加」的键盘行为守卫。
//
// 历史缺陷：DemoDetailPage 对全屏 demo 关闭了 resizeToAvoidBottomInset，
// 键盘弹起时月历卡片仍是固定高度，日面板被挤到几十像素（实测 RenderFlex
// overflow 59px），快速添加输入框被裁到可视区外——用户看到的就是
// 「点一下，输入框不见了」。修法：键盘期间窄屏只保留日面板。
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
  testWidgets('键盘弹起：不溢出，快速添加仍在可视区，月历卡片让位', (tester) async {
    await _pump(tester);

    final field = find.descendant(
      of: find.byType(CalendarMonthPane),
      matching: find.byType(TextField),
    );
    expect(field, findsOneWidget);
    await tester.enterText(field, '草稿');
    await tester.pump();

    // 模拟 300dp 高键盘（内层 Scaffold 会压缩 body）。
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();

    // 进出键盘模式不得重建面板（否则输入内容与焦点都会丢）。
    final current = find.descendant(
      of: find.byType(CalendarMonthPane),
      matching: find.byType(TextField),
    );
    expect(
      tester.widget<TextField>(current).controller?.text,
      '草稿',
      reason: '键盘让位不应重建日面板/输入框',
    );

    // 溢出的 RenderFlex 会以异常形式抛出。
    expect(
      tester.takeException(),
      isNull,
      reason: '键盘弹起后不得 RenderFlex overflow',
    );

    // 月历网格让出高度，日面板独占。
    expect(
      find.byType(CalendarMonthGridContent),
      findsNothing,
      reason: '键盘期间月历卡片应让位给日面板',
    );
    final rect = tester.getRect(
      find.descendant(
        of: find.byType(CalendarMonthPane),
        matching: find.byType(TextField),
      ),
    );
    expect(
      rect.bottom,
      lessThanOrEqualTo(915 - 300 + 1),
      reason: '快速添加输入框必须留在键盘上方（rect=$rect）',
    );
  });

  testWidgets('快速添加：回车建任务并立刻出现在列表', (tester) async {
    final repo = await _pump(tester);
    final field = find.descendant(
      of: find.byType(CalendarMonthPane),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '写周报');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(repo.tasks, hasLength(1));
    expect(repo.tasks.single.title, '写周报');
    expect(
      find.descendant(
        of: find.byType(CalendarMonthPane),
        matching: find.text('写周报'),
      ),
      findsOneWidget,
      reason: '新任务应立刻出现在日面板任务列表中',
    );
    // 让 toast 的延时移除计时器走完，避免测试结束时有 pending timer。
    await tester.pump(const Duration(seconds: 3));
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

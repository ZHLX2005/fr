// fr #32：日历的 iOS 式悬浮卡片菜单 + 删除日程 + 少色块。
//
// 需求原文：「日历模块我还是希望你的设计语言更加贴近于苹果的那种感觉，
// 创建一些组件就是点击按钮，然后出现一个对应的卡片悬浮的功能列表 并且有
// 一定的弹出的缓冲动效 ios的操作逻辑 不要出现这么多的色块，以及不要使用
// 这么多的抽屉，你的抽屉并且没有质感。日历模块我还需要支持对日程的一个
// 删除操作」
//
// 覆盖：
//   · 点「⋯」→ 贴按钮弹出毛玻璃卡片菜单，带弹簧入场（中途 scale < 1）；
//   · 菜单里的「删除」→ iOS 确认弹窗 → 仓储 delete → 任务消失 + 撤销通知；
//   · 时间轴事件块长按 → 出菜单，且不会顺手触发空白区的长按新建（#31）；
//   · 选中日期不再是一整格色块，而是实心圆；事件块不再垫任务色浅底。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_month_pane.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_page.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_palette.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_schedule_panes.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_task_list.dart';
import 'package:xiaodouzi_fr/core/storage/calendar_store.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_providers.dart';
import 'package:xiaodouzi_fr/core/ui/global/dialog/main.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';

class _MemoryRepo implements CalendarTaskRepository {
  final List<CalendarTask> tasks = <CalendarTask>[];
  final List<int> deletedIds = <int>[];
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
      // 与真实仓储同口径：Draft 带得上的字段都落库。
      priority: draft.priority,
      colorValue: draft.colorValue,
      createdAt: now,
      updatedAt: now,
    );
    tasks.add(task);
    return task;
  }

  @override
  Future<void> update(CalendarTask task) async {
    final i = tasks.indexWhere((t) => t.id == task.id);
    if (i >= 0) tasks[i] = task;
  }

  @override
  Future<void> toggleCompleted(CalendarTask task) async {
    await update(
      task.copyWith(
        completedAt: task.completed ? null : DateTime.now(),
        clearCompletedAt: task.completed,
      ),
    );
  }

  @override
  Future<void> delete(int id) async {
    deletedIds.add(id);
    tasks.removeWhere((t) => t.id == id);
  }
}

class _FakeSettings implements KeyValueRepository {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> remove(String key) async => values.remove(key);
}

Future<_MemoryRepo> _pump(
  WidgetTester tester, {
  int initialTab = 1,
  _FakeSettings? settings,
  bool completed = false,
}) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final repo = _MemoryRepo();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  repo.tasks.add(
    CalendarTask(
      id: 1,
      title: '晨会',
      start: today.add(const Duration(hours: 9)),
      end: today.add(const Duration(hours: 10)),
      notes: '站会 15 分钟',
      priority: 2,
      colorValue: 0xFF8A83D4,
      completedAt: completed ? now : null,
      createdAt: now,
      updatedAt: now,
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sqliteCalendarRepositoryProvider.overrideWithValue(repo),
        sqliteSettingsRepositoryProvider.overrideWithValue(
          settings ?? _FakeSettings(),
        ),
      ],
      child: MaterialApp(home: CalendarPage(initialTab: initialTab)),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

/// 菜单卡当前的整体缩放（入场动画中途应 < 1）。
double _popoverScale(WidgetTester tester) {
  // 入场动效是 `Opacity → Transform.scale`，就在卡片（毛玻璃卡）的直接
  // 父链上；找最近的 Transform，读它的 X 轴缩放（z 轴恒为 1，不能用
  // getMaxScaleOnAxis）。再往上还有日历页自己的 Transform.translate
  // （不带缩放），不能误取。
  var scale = 1.0;
  tester.element(find.text('删除')).visitAncestorElements((element) {
    final w = element.widget;
    if (w is Transform) {
      scale = w.transform.entry(0, 0);
      return false;
    }
    return true;
  });
  return scale;
}

void main() {
  group('悬浮卡片菜单', () {
    testWidgets('点任务行「⋯」：菜单贴按钮弹出，带弹簧入场（中途 scale < 1）', (
      tester,
    ) async {
      await _pump(tester);

      final more = find.byKey(const ValueKey('task-menu-1'));
      expect(more, findsOneWidget);
      expect(find.text('删除'), findsNothing);

      await tester.tap(more);
      await tester.pump();
      // 入场动画刚开始：卡片已在树上但还没长到原尺寸。
      expect(find.text('删除'), findsOneWidget);
      final mid = _popoverScale(tester);
      expect(mid, lessThan(1.0), reason: '入场中途应处于放大过程中');
      await tester.pump(const Duration(milliseconds: 60));
      expect(_popoverScale(tester), greaterThan(mid), reason: '应继续放大');

      await tester.pumpAndSettle();
      expect(_popoverScale(tester), moreOrLessEquals(1.0, epsilon: 0.01));

      // 卡片贴着按钮：菜单的右边缘落在按钮附近（不跑到屏幕另一头）。
      final cardRect = tester.getRect(find.text('删除'));
      final buttonRect = tester.getRect(more);
      expect(cardRect.right, greaterThan(buttonRect.left - 80));
      expect(cardRect.right, lessThanOrEqualTo(412 - 8 + 1));

      // 菜单是毛玻璃卡，不是底部抽屉：没有拖拽把手，且位置不贴屏幕底。
      expect(cardRect.bottom, lessThan(915));
    });

    testWidgets('点遮罩关闭；「编辑」先关菜单再开表单', (tester) async {
      await _pump(tester);

      await tester.tap(find.byKey(const ValueKey('task-menu-1')));
      await tester.pumpAndSettle();
      expect(find.text('编辑'), findsOneWidget);

      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      // 菜单已关（菜单里的「删除」不在），编辑抽屉在场（头部标题「编辑」+ 确认钮）。
      expect(find.text('删除'), findsNothing);
      expect(find.text('编辑'), findsOneWidget);
      expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);

      // 表单用遮罩关闭。
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(kIosSheetConfirmKey), findsNothing);

      // 再开一次菜单，点空白处（遮罩）关闭。
      await tester.tap(find.byKey(const ValueKey('task-menu-1')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.text('删除'), findsNothing);
      // 没误删任务。
      expect(find.byKey(const ValueKey('task-menu-1')), findsOneWidget);
    });
  });

  group('删除日程', () {
    testWidgets('任务行菜单 → 删除 → iOS 确认 → 仓储删除 + 任务消失 + 可撤销', (
      tester,
    ) async {
      final repo = await _pump(tester);

      await tester.tap(find.byKey(const ValueKey('task-menu-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      // 确认弹窗是全局 iOS 弹窗套件；取消时什么都不发生。
      expect(find.byType(IosDialogShell), findsOneWidget);
      expect(find.text('确定删除「晨会」吗？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, isEmpty);

      // 再来一次并确认。
      await tester.tap(find.byKey(const ValueKey('task-menu-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(InkWell, '删除'));
      await tester.pumpAndSettle();

      expect(repo.deletedIds, [1]);
      expect(
        find.descendant(
          of: find.byType(CalendarTaskList),
          matching: find.text('晨会'),
        ),
        findsNothing,
      );
      // 删除后有带「撤销」的通知。
      expect(find.textContaining('已删除'), findsOneWidget);
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(repo.tasks, hasLength(1));
      expect(repo.tasks.single.title, '晨会');
      expect(repo.tasks.single.start.hour, 9);

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('撤销删除：已完成的任务回来仍是已完成，备注/优先级/颜色都保住', (
      tester,
    ) async {
      final repo = await _pump(tester, completed: true);
      final before = repo.tasks.single;

      await tester.tap(find.byKey(const ValueKey('task-menu-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(InkWell, '删除'));
      await tester.pumpAndSettle();
      expect(repo.tasks, isEmpty);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      expect(repo.tasks, hasLength(1));
      final after = repo.tasks.single;
      // 仓储 create 固定写未完成（Draft 没有完成态字段），撤销必须补回来。
      expect(after.completed, isTrue);
      expect(after.completedAt, before.completedAt);
      expect(after.title, before.title);
      expect(after.notes, before.notes);
      expect(after.priority, before.priority);
      expect(after.colorValue, before.colorValue);
      expect(after.start, before.start);
      expect(after.end, before.end);

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('时间轴事件块长按：出菜单，且不会顺手新建日程', (tester) async {
      final repo = await _pump(tester, initialTab: 3);

      final block = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is CalendarTimeline && w.days.length == 1,
        ),
        matching: find.text('晨会'),
      );
      expect(block, findsOneWidget);
      // 按在块的上缘手柄区（上下 14px 是拖拽改时长的热区）：长按同样要出菜单。
      final rect = tester.getRect(block);
      await tester.longPressAt(Offset(rect.center.dx, rect.top + 2));
      await tester.pumpAndSettle();

      expect(find.text('删除'), findsOneWidget);
      expect(
        repo.tasks,
        hasLength(1),
        reason: '长按块只出菜单，不能触发空白区的长按新建',
      );

      // 从菜单里删除，同样走确认。
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(InkWell, '删除'));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, [1]);

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('按住手柄超过长按阈值：菜单不抢手势，拖拽仍生效', (tester) async {
      // 裸时间轴上做（整页里手动 startGesture + 两段 moveBy 的结果本身
      // 不稳定，与是否长按无关），并与「不传菜单回调」的基线逐项对照：
      // 加了长按菜单之后，按住再拖的时长结果必须与基线完全一致。
      Future<List<String>> run({required bool withMenu}) async {
        final resizes = <String>[];
        var menus = 0;
        final now = DateTime(2026, 12, 10);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: CalendarTimeline(
                  days: [
                    [
                      CalendarTask(
                        id: 1,
                        title: '晨会',
                        start: DateTime(2026, 12, 10, 9),
                        end: DateTime(2026, 12, 10, 10),
                        createdAt: now,
                        updatedAt: now,
                      ),
                    ],
                  ],
                  dayDates: [now],
                  showNowLine: false,
                  palette: CalendarPalette.of(context),
                  onToggle: (_) {},
                  onResize: (_, s, e) =>
                      resizes.add('${s.hour}:${s.minute}-${e.hour}:${e.minute}'),
                  onTaskMenu: withMenu ? (_, _) => menus++ : null,
                ),
              ),
            ),
          ),
        );
        final handle = find.byKey(const ValueKey('timeline-resize-end-1'));
        final gesture = await tester.startGesture(
          tester.getRect(handle).center,
        );
        // 按住 600ms（超过 500ms 长按阈值）。
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        // 手柄区的菜单必须推迟到抬手：中途弹出会把这根手指后面的 move / up
        // 全抢走（质检抓到的回归）。
        expect(menus, 0, reason: '手柄区长按不应中途弹菜单');
        await gesture.moveBy(const Offset(0, 20));
        await gesture.moveBy(const Offset(0, 32));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(menus, 0, reason: '拖拽改时长时不应弹菜单');
        return resizes;
      }

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final baseline = await run(withMenu: false);
      expect(baseline, isNotEmpty, reason: '基线本身应拉长时长');
      final withMenu = await run(withMenu: true);
      expect(withMenu, baseline, reason: '长按菜单不得改变拖拽结果');
    });

    testWidgets('按住手柄超过长按阈值后原地抬手：菜单在抬手时弹出', (tester) async {
      await _pump(tester, initialTab: 3);

      final endHandle = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is CalendarTimeline && w.days.length == 1,
        ),
        matching: find.byKey(const ValueKey('timeline-resize-end-1')),
      );
      await tester.longPressAt(tester.getRect(endHandle).center);
      await tester.pumpAndSettle();

      expect(find.text('删除'), findsOneWidget);
    });

    testWidgets('按住块体不动（超过长按阈值）不出菜单以外的任何东西', (
      tester,
    ) async {
      final repo = await _pump(tester, initialTab: 3);

      final block = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is CalendarTimeline && w.days.length == 1,
        ),
        matching: find.text('晨会'),
      );
      // 按在块体中央（标题文字的中心落在上缘手柄区里，手柄压在块体之上）。
      final body = find
          .ancestor(of: block, matching: find.byType(GestureDetector))
          .first;
      await tester.longPressAt(tester.getRect(body).center);
      await tester.pumpAndSettle();

      // 菜单在场；同一根手指不会顺带触发「点按开编辑」。
      expect(find.text('删除'), findsOneWidget);
      expect(find.byKey(kIosSheetConfirmKey), findsNothing);
      expect(repo.tasks, hasLength(1));
    });

    testWidgets('日程页任务卡「⋯」：同样能删除', (tester) async {
      final repo = await _pump(tester, initialTab: 4);

      await tester.tap(find.byKey(const ValueKey('agenda-menu-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(InkWell, '删除'));
      await tester.pumpAndSettle();

      expect(repo.deletedIds, [1]);
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('顶栏菜单（替代设置抽屉）', () {
    testWidgets('点 ⋯：弹出菜单，开关切换即时落库，菜单不关', (tester) async {
      final settings = _FakeSettings();
      await _pump(tester, settings: settings);

      await tester.tap(find.byKey(const ValueKey('calendar.topbar.more')));
      await tester.pumpAndSettle();

      expect(find.text('显示已完成'), findsOneWidget);
      expect(find.text('周一作为一周开始'), findsOneWidget);
      expect(find.text('回到今天'), findsOneWidget);
      // 第 3 轮反馈「设置上滑弹窗没用全局组件」：现在就是全局 IosSheet
      // 底部抽屉——有「日历设置」标题行与「完成」圆钮（无阴影）。
      expect(find.text('日历设置'), findsOneWidget);
      expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);

      await tester.tap(find.text('显示已完成'));
      await tester.pump();
      // 开关回调里落库是异步的（unawaited），给微任务一次机会。
      await tester.pump(const Duration(milliseconds: 50));
      expect(settings.values['calendar.showCompleted'], 'false');
      // 开关行点整行不关菜单。
      expect(find.text('显示已完成'), findsOneWidget);

      await tester.tap(find.text('回到今天'));
      await tester.pumpAndSettle();
      expect(find.text('显示已完成'), findsNothing);
    });
  });

  group('少色块', () {
    testWidgets('选中日期是实心圆，不再是整格色块', (tester) async {
      await _pump(tester);

      final now = DateTime.now();
      final cell = find.descendant(
        of: find.byType(CalendarMonthGridContent),
        matching: find.text('${now.day}'),
      );
      expect(cell, findsOneWidget);

      final circles = tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: find.byType(CalendarMonthGridContent),
              matching: find.byType(AnimatedContainer),
            ),
          )
          .toList();
      // 选中日那一格：圆形 + accent 实心底。
      final selected = circles.where((w) {
        final d = w.decoration;
        return d is BoxDecoration &&
            d.shape == BoxShape.circle &&
            d.color != null &&
            d.color!.a > 0;
      });
      expect(selected, hasLength(1));
      // 其余格子没有底色（不是「透明色块」，而是压根不画）。
      final filled = circles.where((w) {
        final d = w.decoration;
        return d is BoxDecoration && d.color != null && d.color!.a > 0;
      });
      expect(filled, hasLength(1));
    });

    testWidgets('时间轴事件块不垫任务色浅底，只留描边', (tester) async {
      await _pump(tester, initialTab: 3);

      final block = find.ancestor(
        of: find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is CalendarTimeline && w.days.length == 1,
          ),
          matching: find.text('晨会'),
        ),
        matching: find.byType(Container),
      );
      final decorated = tester.widgetList<Container>(block).where((w) {
        final d = w.decoration;
        return d is BoxDecoration && d.borderRadius != null;
      });
      expect(decorated, isNotEmpty);
      for (final c in decorated) {
        final d = c.decoration! as BoxDecoration;
        expect(d.color, anyOf(isNull, Colors.transparent));
        expect(d.border, isNotNull, reason: '强调只由描边承担');
      }
    });
  });
}

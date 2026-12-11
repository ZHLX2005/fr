// 日历抽屉改版（#34）的回归测试：
//   · 新建 / 编辑抽屉 = iOS 抽屉：左 ✕ / 标题 / 右 ✓，保存动作只在头部；
//   · 正文是设置卡（标题卡 + 时间卡），结束时间沿用现有推导（编辑保持原时长）；
//   · 「更多设置」展开后才是全天开关与备注；
//   · 日期 / 时间选择器也改成同一套头，✕ 取消、✓ 确认。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_palette.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_pickers.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_task_sheet.dart';
import 'package:xiaodouzi_fr/core/theme/app_theme.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';

Widget _app(Widget home) {
  return MaterialApp(
    theme: AppTheme.getThemeData(AppThemeMode.zen),
    home: home,
  );
}

CalendarTask _sampleTask() {
  final now = DateTime(2026, 12, 11, 8);
  return CalendarTask(
    id: 1,
    title: '晨会',
    notes: '站会 15 分钟',
    start: DateTime(2026, 12, 11, 9),
    end: DateTime(2026, 12, 11, 10),
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('日程抽屉（新建 / 编辑）', () {
    testWidgets('新建：左 ✕ / 标题 / 右 ✓ 的头，底部没有保存按钮；标题为空时 ✓ 禁用', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      CalendarTaskDraft? draft;
      var closed = false;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    draft = await showCalendarTaskSheet(
                      context,
                      initialDate: DateTime(2026, 12, 11),
                    );
                    closed = true;
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      // 头：左 ✕、中标题「新建」、右 ✓。
      expect(find.text('新建'), findsOneWidget);
      final closeRect = tester.getRect(find.byKey(kIosSheetCloseKey));
      final titleRect = tester.getRect(find.text('新建'));
      final confirmRect = tester.getRect(find.byKey(kIosSheetConfirmKey));
      expect(closeRect.center.dx, lessThan(titleRect.center.dx));
      expect(titleRect.center.dx, lessThan(confirmRect.center.dx));

      // 保存动作在头部而不是抽屉底部：底部没有「添加任务 / 保存修改」。
      expect(find.text('添加任务'), findsNothing);
      expect(find.text('保存修改'), findsNothing);
      final titleFieldRect = tester.getRect(find.byType(TextField).first);
      expect(
        confirmRect.bottom,
        lessThan(titleFieldRect.top),
        reason: '确认钮在抽屉头部，正文里不再放保存按钮',
      );

      // 正文是设置卡：标题卡 + 时间卡（开始 / 结束 / 更多设置）。
      expect(find.byType(IosSettingsCard), findsNWidgets(2));
      expect(find.text('开始'), findsOneWidget);
      expect(find.text('结束'), findsOneWidget);
      expect(find.text('更多设置'), findsOneWidget);
      expect(find.text('全天任务'), findsNothing, reason: '更多设置默认收起');

      // 标题为空：点 ✓ 不关抽屉、不产出 draft。
      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();
      expect(find.text('新建'), findsOneWidget);
      expect(closed, isFalse);
      expect(draft, isNull);

      // 填标题后可保存；开始时间默认取当前时刻、结束默认 +1 小时。
      await tester.enterText(find.byType(TextField).first, '整理会议记录');
      await tester.pump();
      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();

      expect(closed, isTrue);
      expect(draft?.title, '整理会议记录');
      expect(draft?.allDay, isFalse);
      expect(draft?.start.year, 2026);
      expect(draft?.start.month, 12);
      expect(draft?.start.day, 11);
      expect(draft!.end!.difference(draft!.start), const Duration(hours: 1));
    });

    testWidgets('点 ✕ 关闭：不落 draft', (tester) async {
      CalendarTaskDraft? draft;
      var closed = false;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    draft = await showCalendarTaskSheet(
                      context,
                      initialDate: DateTime(2026, 12, 11),
                    );
                    closed = true;
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '临时标题');
      await tester.pump();

      await tester.tap(find.byKey(kIosSheetCloseKey));
      await tester.pumpAndSettle();
      expect(find.text('新建'), findsNothing);
      expect(closed, isTrue);
      expect(draft, isNull);
    });

    testWidgets('更多设置：展开后才是全天开关与备注；全天任务落当天 0 点 → 次日 0 点', (tester) async {
      CalendarTaskDraft? draft;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    draft = await showCalendarTaskSheet(
                      context,
                      initialDate: DateTime(2026, 12, 11),
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('全天任务'), findsNothing);

      await tester.tap(find.text('更多设置'));
      await tester.pumpAndSettle();
      expect(find.text('全天任务'), findsOneWidget);
      expect(find.byType(IosSwitch), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(2), reason: '备注输入随展开出现');

      await tester.enterText(find.byType(TextField).first, '休息');
      await tester.tap(find.byType(IosSwitch));
      await tester.pumpAndSettle();
      // 全天：两列的时刻都变成「全天」。
      expect(find.text('全天'), findsNWidgets(2));

      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();
      expect(draft?.allDay, isTrue);
      expect(draft?.start, DateTime(2026, 12, 11));
      expect(draft?.end, DateTime(2026, 12, 12));
    });

    testWidgets('编辑：预填标题与起止时刻；改开始日期后结束跟着平移（保持原时长）', (tester) async {
      CalendarTaskDraft? draft;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    draft = await showCalendarTaskSheet(
                      context,
                      initialDate: DateTime(2026, 12, 11),
                      initialTask: _sampleTask(),
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('编辑'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller?.text,
        '晨会',
      );
      final startColumn = find.byKey(
        const ValueKey('calendar.taskSheet.start'),
      );
      final endColumn = find.byKey(const ValueKey('calendar.taskSheet.end'));
      expect(
        find.descendant(of: startColumn, matching: find.text('09:00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: endColumn, matching: find.text('10:00')),
        findsOneWidget,
      );

      // 点开始列的日期 → 日期选择抽屉 → 选 15 日 → ✓。
      await tester.tap(
        find.descendant(of: startColumn, matching: find.text('12月11日')),
      );
      await tester.pumpAndSettle();
      expect(find.text('选择日期'), findsOneWidget);
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kIosSheetConfirmKey).last);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: startColumn, matching: find.text('12月15日')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: endColumn, matching: find.text('12月15日')),
        findsOneWidget,
        reason: '改开始日期后结束跟着平移',
      );

      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();
      expect(draft?.title, '晨会');
      expect(draft?.start, DateTime(2026, 12, 15, 9));
      expect(draft?.end, DateTime(2026, 12, 15, 10));
      expect(draft?.notes, '站会 15 分钟');
    });
  });

  group('日历选择器抽屉', () {
    testWidgets('日期：左 ✕ 右 ✓ 的头、没有底部按钮；✓ 返回所选日期、✕ 返回 null', (tester) async {
      DateTime? picked = DateTime(2000);
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    picked = await showCalendarDatePicker(
                      context,
                      palette: CalendarPalette.of(context),
                      initialDate: DateTime(2026, 12, 11),
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('选择日期'), findsOneWidget);
      expect(find.byKey(kIosSheetCloseKey), findsOneWidget);
      expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);
      expect(
        find.textContaining('选择 2026年'),
        findsNothing,
        reason: '底部确认按钮已移除',
      );

      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();
      expect(picked, DateTime(2026, 12, 15));

      // ✕ = 取消。
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kIosSheetCloseKey));
      await tester.pumpAndSettle();
      expect(picked, isNull);
    });

    testWidgets('时间：✓ 返回所选时刻、✕ 返回 null', (tester) async {
      TimeOfDay? picked = const TimeOfDay(hour: 0, minute: 0);
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    picked = await showCalendarTimePicker(
                      context,
                      palette: CalendarPalette.of(context),
                      initialTime: const TimeOfDay(hour: 17, minute: 30),
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('选择时间'), findsOneWidget);
      expect(find.byKey(kIosSheetCloseKey), findsOneWidget);
      expect(find.byKey(kIosSheetConfirmKey), findsOneWidget);
      expect(find.textContaining('确定 '), findsNothing, reason: '底部确认按钮已移除');

      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();
      expect(picked, const TimeOfDay(hour: 17, minute: 30));

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kIosSheetCloseKey));
      await tester.pumpAndSettle();
      expect(picked, isNull);
    });
  });
}

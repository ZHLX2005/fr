// 任务提醒（#78）的回归测试：
//   · 触发时刻计算：提前量 / 次数 / 间隔的排布口径（对齐系统时钟稍后提醒）；
//   · 全天任务提醒基准 = 当天 09:00（开始时刻是 0 点，午夜响铃无意义）；
//   · 模型字段与 SQLite 行的双向往返；旧库无提醒列时的默认值；
//   · 表单：更多设置里的提醒行 / 次数 / 间隔，启用与关闭的联动与 draft 落值。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_task_sheet.dart';
import 'package:xiaodouzi_fr/core/calendar/reminder/calendar_reminder_scheduler.dart';
import 'package:xiaodouzi_fr/core/theme/app_theme.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';

Widget _app(Widget home) {
  return MaterialApp(theme: AppTheme.getThemeData(AppThemeMode.zen), home: home);
}

CalendarTask _task({
  DateTime? start,
  bool allDay = false,
  int? lead,
  int count = 1,
  int interval = 10,
  bool repeatsAnnually = false,
}) {
  final base = start ?? DateTime(2026, 12, 12, 10);
  return CalendarTask(
    id: 1,
    title: '晨会',
    start: base,
    end: allDay ? null : base.add(const Duration(hours: 1)),
    allDay: allDay,
    reminderLeadMinutes: lead,
    reminderCount: count,
    reminderIntervalMinutes: interval,
    repeatsAnnually: repeatsAnnually,
    createdAt: base,
    updatedAt: base,
  );
}

void main() {
  group('触发时刻排布', () {
    test('未配置提醒（lead = null）：空表', () {
      final times = reminderFireTimes(
        start: DateTime(2026, 12, 12, 10),
        leadMinutes: null,
        count: 3,
        intervalMinutes: 10,
      );
      expect(times, isEmpty);
    });

    test('首次按提前量，之后每隔间隔再响一次，共 count 次', () {
      final times = reminderFireTimes(
        start: DateTime(2026, 12, 12, 10),
        leadMinutes: 30,
        count: 3,
        intervalMinutes: 10,
      );
      expect(times, <DateTime>[
        DateTime(2026, 12, 12, 9, 30),
        DateTime(2026, 12, 12, 9, 40),
        DateTime(2026, 12, 12, 9, 50),
      ]);
    });

    test('准时提醒（lead = 0）：首次落在开始时刻', () {
      final times = reminderFireTimes(
        start: DateTime(2026, 12, 12, 10),
        leadMinutes: 0,
        count: 2,
        intervalMinutes: 5,
      );
      expect(times, <DateTime>[
        DateTime(2026, 12, 12, 10),
        DateTime(2026, 12, 12, 10, 5),
      ]);
    });

    test('次数 1：只有第一次', () {
      final times = reminderFireTimes(
        start: DateTime(2026, 12, 12, 10),
        leadMinutes: 15,
        count: 1,
        intervalMinutes: 30,
      );
      expect(times, <DateTime>[DateTime(2026, 12, 12, 9, 45)]);
    });

    test('全天任务提醒基准 = 当天 09:00', () {
      final task = _task(
        start: DateTime(2026, 12, 12),
        allDay: true,
        lead: 15,
        count: 2,
        interval: 10,
      );
      final times = reminderFireTimes(
        start: task.reminderBase,
        leadMinutes: task.reminderLeadMinutes,
        count: task.reminderCount,
        intervalMinutes: task.reminderIntervalMinutes,
      );
      expect(times, <DateTime>[
        DateTime(2026, 12, 12, 8, 45),
        DateTime(2026, 12, 12, 8, 55),
      ]);
    });

    test('通知 id 段位：taskId * 10 + 次序，单任务各次不冲突', () {
      expect(reminderNotificationId(7, 0), 70);
      expect(reminderNotificationId(7, 4), 74);
      expect(reminderNotificationId(8, 0), 80);
    });

    test('每年重复：今年时刻未过 → 排今年 + 明年两个年度', () {
      final bases = CalendarReminderScheduler.annualReminderBases(
        DateTime(2026, 12, 12, 10),
        DateTime(2026, 12, 10, 8),
      );
      expect(bases, <DateTime>[
        DateTime(2026, 12, 12, 10),
        DateTime(2027, 12, 12, 10),
      ]);
    });

    test('每年重复：今年时刻已过 → 从明年起排两个年度', () {
      final bases = CalendarReminderScheduler.annualReminderBases(
        DateTime(2026, 12, 12, 10),
        DateTime(2026, 12, 13, 8),
      );
      expect(bases, <DateTime>[
        DateTime(2027, 12, 12, 10),
        DateTime(2028, 12, 12, 10),
      ]);
    });
  });

  group('模型与行序列化', () {
    test('toRow / fromRow 双向往返（含提醒三字段）', () {
      final task = _task(lead: 30, count: 3, interval: 5);
      final restored = CalendarTask.fromRow(task.toRow());
      expect(restored.reminderLeadMinutes, 30);
      expect(restored.reminderCount, 3);
      expect(restored.reminderIntervalMinutes, 5);
      expect(restored.hasReminder, isTrue);
      expect(restored.repeatsAnnually, isFalse);
    });

    test('每年重复标志：toRow / fromRow 双向往返；旧库行默认 false', () {
      final task = _task(lead: 15, repeatsAnnually: true);
      final restored = CalendarTask.fromRow(task.toRow());
      expect(restored.repeatsAnnually, isTrue);

      final row = task.toRow()..remove('repeats_annually');
      expect(CalendarTask.fromRow(row).repeatsAnnually, isFalse);
    });

    test('未配置提醒：lead 为 null、次数/间隔存默认值', () {
      final task = _task();
      expect(task.hasReminder, isFalse);
      final restored = CalendarTask.fromRow(task.toRow());
      expect(restored.reminderLeadMinutes, isNull);
      expect(restored.reminderCount, 1);
      expect(restored.reminderIntervalMinutes, 10);
    });

    test('旧库行（无提醒列）：默认不提醒，不炸', () {
      final task = _task(lead: 15);
      final row = task.toRow()
        ..remove('reminder_lead_minutes')
        ..remove('reminder_count')
        ..remove('reminder_interval_minutes');
      final restored = CalendarTask.fromRow(row);
      expect(restored.reminderLeadMinutes, isNull);
      expect(restored.reminderCount, 1);
      expect(restored.reminderIntervalMinutes, 10);
    });

    test('copyWith：clearReminderLeadMinutes 能把提醒关掉', () {
      final task = _task(lead: 30, count: 2);
      final off = task.copyWith(clearReminderLeadMinutes: true);
      expect(off.reminderLeadMinutes, isNull);
      expect(off.reminderCount, 2, reason: '次数保留，只是关闭提醒');
      final on = off.copyWith(reminderLeadMinutes: 0);
      expect(on.reminderLeadMinutes, 0);
    });
  });

  group('任务抽屉提醒 UI', () {
    /// 打开任务抽屉并展开「更多设置」；onDraft 接保存（✓）产出的表单值。
    Future<void> pumpSheet(
      WidgetTester tester, {
      CalendarTask? initialTask,
      required ValueChanged<CalendarTaskDraft?> onDraft,
    }) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    onDraft(
                      await showCalendarTaskSheet(
                        context,
                        initialDate: DateTime(2026, 12, 12),
                        initialTask: initialTask,
                      ),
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
      // 编辑带提醒 / 全天 / 有备注的任务时「更多设置」默认已展开，别再点关。
      if (find.text('全天任务').evaluate().isEmpty) {
        await tester.tap(find.text('更多设置'));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('新建：提醒默认「不提醒」，次数/间隔行不出现', (tester) async {
      await pumpSheet(tester, onDraft: (_) {});

      expect(find.text('提醒'), findsOneWidget);
      expect(find.text('不提醒'), findsOneWidget);
      expect(find.text('提醒次数'), findsNothing);
      expect(find.text('提醒间隔'), findsNothing);
    });

    testWidgets('启用提醒：点行弹全局件选择抽屉，选「准时」后子行出现，次数/间隔可改并落 draft', (
      tester,
    ) async {
      CalendarTaskDraft? draft;
      await pumpSheet(tester, onDraft: (d) => draft = d);

      // 提前行：点行弹选择抽屉（第 6 轮反馈：不再内联展开 chip）。
      await tester.tap(find.text('提醒'));
      await tester.pumpAndSettle();
      expect(find.text('5 分钟前'), findsOneWidget, reason: '提前量选择抽屉展开');

      await tester.tap(find.text('准时'));
      await tester.pumpAndSettle();
      expect(find.text('提醒次数'), findsOneWidget);
      expect(find.text('1 次'), findsOneWidget);
      expect(find.text('提醒间隔'), findsOneWidget);
      expect(find.text('10 分钟'), findsOneWidget);

      // 次数：点行弹选择抽屉，点「3 次」即回。
      await tester.tap(find.text('提醒次数'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3 次'));
      await tester.pumpAndSettle();

      // 间隔：点行弹滚轮时间 picker（时 + 分），把分钟轮从 10 拨到 05。
      // 触控 slop 的消耗量不确定，单次大拖拽落点不稳；40px 小步下拖每步
      // 至多降 1 档（单调不跳档），用拨轮下方的换算说明行做自校验。
      await tester.tap(find.text('提醒间隔'));
      await tester.pumpAndSettle();
      final wheels = find.byType(ListWheelScrollView);
      expect(wheels, findsNWidgets(2), reason: '时 + 分两列滚轮');
      final caption = find.byKey(const ValueKey('calendar.intervalCaption'));
      String captionText() => tester.widget<Text>(caption).data!;
      for (var i = 0; i < 24 && captionText() != '提醒间隔 5 分钟'; i++) {
        await tester.drag(wheels.last, const Offset(0, 40)); // 下拖 = 数字减小
        await tester.pumpAndSettle();
      }
      expect(captionText(), '提醒间隔 5 分钟', reason: '分钟轮应拨到 05');
      await tester.tap(
        find.descendant(
          of: find.byType(IosSheet).last,
          matching: find.byKey(kIosSheetConfirmKey),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '晨会');
      await tester.pump();
      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();

      expect(draft?.reminderLeadMinutes, 0);
      expect(draft?.reminderCount, 3);
      expect(draft?.reminderIntervalMinutes, 5);
    });

    testWidgets('关闭提醒：选回「不提醒」后子行收起，draft 的 lead 为 null', (
      tester,
    ) async {
      CalendarTaskDraft? draft;
      await pumpSheet(tester, onDraft: (d) => draft = d);

      await tester.tap(find.text('提醒'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('准时'));
      await tester.pumpAndSettle();
      // 再次点行弹抽屉：抽屉里的「不提醒」选项与行尾摘要文案同名，按
      // 顶层抽屉作用域收窄。
      await tester.tap(find.text('提醒'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(IosSheet).last,
          matching: find.text('不提醒'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('提醒次数'), findsNothing);

      await tester.enterText(find.byType(TextField).first, '晨会');
      await tester.pump();
      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();

      expect(draft?.reminderLeadMinutes, isNull);
    });

    testWidgets('编辑：已有提醒预填（提前 30 分钟 × 3 次 × 5 分钟间隔）', (
      tester,
    ) async {
      CalendarTaskDraft? draft;
      await pumpSheet(
        tester,
        initialTask: _task(
          start: DateTime(2026, 12, 12, 9),
          lead: 30,
          count: 3,
          interval: 5,
        ),
        onDraft: (d) => draft = d,
      );

      expect(find.text('30 分钟前'), findsOneWidget);
      expect(find.text('3 次'), findsOneWidget);
      expect(find.text('5 分钟'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '晨会');
      await tester.pump();
      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();

      expect(draft?.reminderLeadMinutes, 30);
      expect(draft?.reminderCount, 3);
      expect(draft?.reminderIntervalMinutes, 5);
    });
  });
}

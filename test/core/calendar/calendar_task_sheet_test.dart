// 日历抽屉改版（#34）的回归测试：
//   · 新建 / 编辑抽屉 = iOS 抽屉：左 ✕ / 标题 / 右 ✓，保存动作只在头部；
//   · 正文是设置卡（标题卡 + 时间卡），结束时间沿用现有推导（编辑保持原时长）；
//   · 「更多设置」展开后才是全天开关与备注；
//   · 日期 / 时间选择器也改成同一套头，✕ 取消、✓ 确认。
//   · 任务抽屉是通栏贴底形态（左右底三条边贴屏），且几何与键盘无关
//     （键盘弹起时顶边与高度完全不变）；IosSheet 组件统一贴底通栏，
//     日期 / 时间选择器同样贴底。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_palette.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_pickers.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_task_sheet.dart';
import 'package:xiaodouzi_fr/core/theme/app_theme.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';
import 'package:xiaodouzi_fr/core/ui/global/sheet/main.dart';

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
  group('日程抽屉几何：通栏贴底 + 键盘不压缩', () {
    // 2x 屏：FakeViewPadding 走物理像素，逻辑尺寸 412×915。
    const dpr = 2.0;
    const logicalWidth = 412.0;
    const logicalHeight = 915.0;

    void setPhoneView(WidgetTester tester, {double height = logicalHeight}) {
      tester.view.physicalSize = Size(logicalWidth * dpr, height * dpr);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
    }

    /// 抽屉卡面本体：`BaseSheetScaffold` 自身是撑满屏宽的 Padding，
    /// 真正体现「贴边 / 留白」的是它里面那张卡（最外层的 DecoratedBox）。
    Rect cardRect(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byType(BaseSheetScaffold),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );

    Future<void> openTaskSheet(WidgetTester tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showCalendarTaskSheet(
                    context,
                    initialDate: DateTime(2026, 12, 11),
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
    }

    testWidgets('左 / 右 / 底三条边贴屏幕边，高度 = 0.94 屏高', (tester) async {
      setPhoneView(tester);
      await openTaskSheet(tester);

      final rect = cardRect(tester);
      expect(rect.left, moreOrLessEquals(0, epsilon: 0.5));
      expect(rect.right, moreOrLessEquals(logicalWidth, epsilon: 0.5));
      expect(rect.bottom, moreOrLessEquals(logicalHeight, epsilon: 0.5));
      expect(
        rect.height,
        moreOrLessEquals(logicalHeight * 0.94, epsilon: 0.5),
        reason: '通栏抽屉取屏高固定比例，比旧的 0.92 更高',
      );
    });

    testWidgets('键盘弹起：抽屉顶边与高度完全不变，头部纹丝不动', (tester) async {
      setPhoneView(tester);
      await openTaskSheet(tester);

      final sheetBefore = cardRect(tester);
      final headerBefore = tester.getRect(find.byKey(kIosSheetCloseKey));

      // 300dp 高的键盘（物理像素）。
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * dpr);
      await tester.pumpAndSettle();

      final sheetAfter = cardRect(tester);
      final headerAfter = tester.getRect(find.byKey(kIosSheetCloseKey));

      expect(
        sheetAfter.top,
        moreOrLessEquals(sheetBefore.top, epsilon: 0.5),
        reason: '键盘不得把抽屉整体上抬',
      );
      expect(
        sheetAfter.height,
        moreOrLessEquals(sheetBefore.height, epsilon: 0.5),
        reason: '键盘不得压缩抽屉高度',
      );
      expect(
        headerAfter.top,
        moreOrLessEquals(headerBefore.top, epsilon: 0.5),
        reason: '头部（✕ / 标题 / ✓）在键盘动画期间不动',
      );
      expect(
        sheetAfter.bottom,
        moreOrLessEquals(logicalHeight, epsilon: 0.5),
        reason: '抽屉仍贴屏幕底边，键盘直接盖住下半部分',
      );

      // 收起键盘后同样回到原样（无残留位移）。
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      final sheetReset = cardRect(tester);
      expect(sheetReset.top, moreOrLessEquals(sheetBefore.top, epsilon: 0.5));
      expect(
        sheetReset.height,
        moreOrLessEquals(sheetBefore.height, epsilon: 0.5),
      );
    });

    testWidgets('键盘弹起后备注框可滚到键盘上方，抽屉几何仍不变', (tester) async {
      // 用矮屏：内容比「抽屉 - 键盘」高，才需要滚动（高屏内容本来就全在键盘上方）。
      const shortHeight = 620.0;
      setPhoneView(tester, height: shortHeight);
      await openTaskSheet(tester);

      // 展开更多设置 → 备注框出现。
      await tester.tap(find.text('更多设置'));
      await tester.pumpAndSettle();
      final notesField = find.byType(TextField).last;
      expect(find.byType(TextField), findsNWidgets(2));

      final scrollView = find.byType(SingleChildScrollView).last;
      // 正文滚动区自己的 Scrollable（内层 TextField 也有各自的滚动区，取第一个）。
      ScrollPosition position() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: scrollView,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;

      final viewportClosed = position().viewportDimension;
      final sheetBefore = cardRect(tester);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * dpr);
      await tester.pumpAndSettle();

      // 滚动视口收缩到键盘上沿（抽屉自身不动，收缩的只是正文视口）。
      expect(
        position().viewportDimension,
        moreOrLessEquals(viewportClosed - 300, epsilon: 0.5),
        reason: '正文视口应让出键盘高度，否则备注永远「在视口内」而滚不动',
      );
      expect(
        position().maxScrollExtent,
        greaterThan(0),
        reason: '让出键盘后正文必须可滚动，备注才有机会被带到键盘上方',
      );

      // 滚到底：备注框整个落在键盘上沿之上。
      await tester.drag(scrollView, const Offset(0, -400));
      await tester.pumpAndSettle();
      final notesRect = tester.getRect(notesField);
      expect(
        notesRect.bottom,
        lessThanOrEqualTo(shortHeight - 300 + 0.5),
        reason: '备注框应能滚到键盘上方（rect=$notesRect）',
      );

      final sheetAfter = cardRect(tester);
      expect(
        sheetAfter.top,
        moreOrLessEquals(sheetBefore.top, epsilon: 0.5),
        reason: '为让备注可见不得改变抽屉高度 / 位置',
      );
      expect(
        sheetAfter.height,
        moreOrLessEquals(sheetBefore.height, epsilon: 0.5),
      );
    });

    testWidgets('日期选择器同样是贴底通栏（IosSheet 组件统一形态）', (tester) async {
      setPhoneView(tester);
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showCalendarDatePicker(
                    context,
                    palette: CalendarPalette.of(context),
                    initialDate: DateTime(2026, 12, 11),
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      final rect = cardRect(tester);
      expect(rect.left, moreOrLessEquals(0, epsilon: 0.5));
      expect(rect.right, moreOrLessEquals(logicalWidth, epsilon: 0.5));
      expect(
        rect.bottom,
        moreOrLessEquals(logicalHeight, epsilon: 0.5),
        reason: '选择器抽屉与任务抽屉一样贴底通栏',
      );
    });
  });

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

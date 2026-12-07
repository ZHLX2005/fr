// 容器变换（月⇄年）的几何一致性与交接连续性守卫。
//
// 三个曾发生的缺陷（均由逐帧探测实测确认，非推断）：
//
// 1. ghost 网格 rowHeight 落到默认值 kCalendarRowHeight(56)，而真实月页按
//    视口传 calendarRowHeightFor(...)（窄屏 52）。ghost 内部 OverflowBox 按
//    5×56=280 撑开并溢出绘制，t=1 恒等时与真实网格对不上 → 交接跳变。
//
// 2. ghost 底色用 palette.background，而真实网格区在卡片内（surface）。
//
// 3. 源面板在 ghost 插入那一帧被 _morphKeepFade 置 0 硬切：卡片外观、周条、
//    抓手、日面板（月→年）或 11 张年卡（年→月）在同一帧全部消失，屏幕上
//    只剩 ghost 的裸网格。改为由 curve 驱动在转场前 45% 淡出。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_capsule_nav.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_month_pane.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_page.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_year_pane.dart';
import 'package:xiaodouzi_fr/core/storage/calendar_store.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_providers.dart';

class _FakeRepo implements CalendarTaskRepository {
  @override
  Future<List<CalendarTask>> tasksOnDay(
    DateTime day, {
    bool includeCompleted = true,
  }) async => [];

  @override
  Future<Set<String>> taskDateKeysBetween(
    DateTime start,
    DateTime end, {
    bool includeCompleted = true,
  }) async => {};

  @override
  Future<CalendarTask> create(CalendarTaskDraft draft) async {
    final now = DateTime.now();
    return CalendarTask(
      id: 1,
      title: 't',
      start: now,
      createdAt: now,
      updatedAt: now,
    );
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

Future<void> _pump(WidgetTester tester, {int initialTab = 1}) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sqliteCalendarRepositoryProvider.overrideWithValue(_FakeRepo()),
        sqliteSettingsRepositoryProvider.overrideWithValue(_FakeSettings()),
      ],
      child: MaterialApp(home: CalendarPage(initialTab: initialTab)),
    ),
  );
  await tester.pumpAndSettle();
}

double _effectiveOpacity(WidgetTester tester, Finder target) {
  final nodes = target.evaluate();
  if (nodes.isEmpty) return 0.0;
  var opacity = 1.0;
  nodes.first.visitAncestorElements((element) {
    final w = element.widget;
    if (w is Opacity) {
      opacity *= w.opacity;
    } else if (w is FadeTransition) {
      opacity *= w.opacity.value;
    }
    return true;
  });
  return opacity;
}

/// ghost plate 定位器：overlay 里的纯色面板（antiAlias 裁剪 + 16/22 圆角），
/// 页面内的真实卡片都不带 clipBehavior，不会误匹配。
Finder _plateFinder() => find.byWidgetPredicate((w) {
  if (w is! Container || w.clipBehavior != Clip.antiAlias) return false;
  return _decorationRadiusX(w) == 22 || _decorationRadiusX(w) == 16;
});

/// 取 Container 装饰的圆角 x 值（无装饰/非圆角装饰返回 0）。
/// 注意 BorderRadius 没有值语义的 ==，必须比较分量。
double _decorationRadiusX(Container container) {
  final decoration = container.decoration;
  if (decoration is! BoxDecoration) return 0;
  final radius = decoration.borderRadius;
  if (radius is! BorderRadius) return 0;
  return radius.topLeft.x;
}

void main() {
  testWidgets('月→年：ghost 与真实网格同参，源面板不硬切，交接连续', (
    tester,
  ) async {
    await _pump(tester);

    final real = tester
        .widget<CalendarMonthGridContent>(
          find.byType(CalendarMonthGridContent).first,
        );
    final realRowHeight = real.rowHeight;

    await tester.tap(
      find.descendant(
        of: find.byType(CalendarCapsuleNav),
        matching: find.text('年'),
      ),
    );

    // 真实月历整卡矩形（ghost 盒子 t=0 的对齐目标）。
    final realCardRect = tester.getRect(
      find.ancestor(
        of: find.byKey(kCalendarMonthHandleKey),
        matching: find.byWidgetPredicate(
          (w) => w is Container && _decorationRadiusX(w) == 22,
        ),
      ).first,
    );

    var sawGhost = false;
    Rect? firstGhostRect;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final grids = find.byType(CalendarMonthGridContent);
      final year = _effectiveOpacity(tester, find.byType(CalendarYearPane));
      final month = _effectiveOpacity(tester, find.byType(CalendarMonthPane));
      final ghostVisible = grids.evaluate().length >= 2;

      // 源面板不得在 ghost 插入的那一帧被硬切。
      if (i == 1) {
        expect(
          month,
          greaterThan(0.9),
          reason: 'ghost 插入帧源面板被硬切（month=$month），'
              '卡片外观/周条/抓手/日面板会同时消失',
        );
      }

      // 原型式「经背景过渡」：源/目标面板允许同时淡（backK→0 与 paneD 起
      // 淡入之间有窗口），但这个窗口里 ghost 必须在场——屏幕不能只剩背景。
      if (year + month < 0.5) {
        expect(
          ghostVisible,
          isTrue,
          reason: '第 $i 帧两面板同时过淡（year=$year month=$month）'
              '且 ghost 缺席——全屏只剩背景',
        );
      }

      if (ghostVisible) {
        final ghost = tester.widget<CalendarMonthGridContent>(grids.last);
        expect(
          ghost.rowHeight,
          realRowHeight,
          reason: 'ghost rowHeight=${ghost.rowHeight} 与真实 $realRowHeight '
              '不一致，交接必跳',
        );
        // 月→年：ghost 整卡盒子起点（t=0 恒等态）必须就是真实月卡矩形，
        // 终点才是年卡矩形——方向别弄反。
        if (!sawGhost) {
          final plate = _plateFinder();
          if (plate.evaluate().isNotEmpty) {
            firstGhostRect = tester.getRect(plate.first);
          }
        }
        sawGhost = true;
      }
    }
    expect(sawGhost, isTrue, reason: '全程未观察到 ghost');
    expect(firstGhostRect, isNotNull, reason: '未定位到 ghost plate');
    await tester.pumpAndSettle();

    expect(
      (firstGhostRect!.left - realCardRect.left).abs(),
      lessThan(1.0),
      reason: 'ghost 起点左边界 ${firstGhostRect.left} 与真实月卡 '
          '${realCardRect.left} 不一致——量错了矩形',
    );
    expect(
      (firstGhostRect.top - realCardRect.top).abs(),
      lessThan(1.0),
      reason: 'ghost 起点上边界 ${firstGhostRect.top} 与真实月卡 '
          '${realCardRect.top} 不一致',
    );
    expect(
      (firstGhostRect.height - realCardRect.height).abs(),
      lessThan(1.0),
      reason: 'ghost 起点高度 ${firstGhostRect.height} 与真实月卡 '
          '${realCardRect.height} 不一致',
    );
  });

  testWidgets('年→月：ghost 与真实网格同参，源面板不硬切，交接连续', (
    tester,
  ) async {
    await _pump(tester, initialTab: 0);

    // 年页此刻没有月网格；取真实 rowHeight 只能等月页布局后。
    // 被点年卡矩形：expand ghost 在 t=0 被 transform 映射到起点年卡，
    // 对齐目标是被点卡，不是落点月卡（getRect 返回 transform 后的全局框）。
    final tappedMonth = DateTime.now().month;
    final tappedCardRect = tester.getRect(
      find.ancestor(
        of: find.text('$tappedMonth月'),
        matching: find.byWidgetPredicate(
          (w) => w is Container && _decorationRadiusX(w) == 16,
        ),
      ).first,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(CalendarCapsuleNav),
        matching: find.text('月'),
      ),
    );

    var sawGhost = false;
    Rect? firstGhostRect;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final year = _effectiveOpacity(tester, find.byType(CalendarYearPane));
      final month = _effectiveOpacity(tester, find.byType(CalendarMonthPane));

      if (i == 1) {
        expect(
          year,
          greaterThan(0.9),
          reason: 'ghost 插入帧源面板（年页）被硬切（year=$year），'
              '11 张年卡会同时消失',
        );
      }

      // 原型式「经背景过渡」：两面板允许同时淡，但该窗口里 ghost（年页
      // 12 卡 + ghost 克隆 = 13 张迷你卡）必须在场。
      if (year + month < 0.5) {
        final miniCards =
            find.byType(CalendarMiniMonthCard).evaluate().length;
        expect(
          miniCards,
          greaterThanOrEqualTo(13),
          reason: '第 $i 帧两面板同时过淡（year=$year month=$month）'
              '且 ghost 缺席（迷你卡 $miniCards 张）——全屏只剩背景',
        );
      }

      if (!sawGhost) {
        final miniCards =
            find.byType(CalendarMiniMonthCard).evaluate().length;
        if (miniCards >= 13) {
          final plate = _plateFinder();
          if (plate.evaluate().isNotEmpty) {
            firstGhostRect = tester.getRect(plate.first);
          }
          sawGhost = true;
        }
      }
    }
    expect(sawGhost, isTrue, reason: '全程未观察到 ghost');
    expect(firstGhostRect, isNotNull, reason: '未定位到 ghost plate');
    await tester.pumpAndSettle();

    // ghost 起点必须与被点年卡重合（t=0 恒等映射到 startRect）。
    expect(
      (firstGhostRect!.left - tappedCardRect.left).abs(),
      lessThan(1.0),
      reason: 'ghost 起点左边界 ${firstGhostRect.left} 与被点年卡 '
          '${tappedCardRect.left} 不一致',
    );
    expect(
      (firstGhostRect.width - tappedCardRect.width).abs(),
      lessThan(1.0),
      reason: 'ghost 起点宽度 ${firstGhostRect.width} 与被点年卡 '
          '${tappedCardRect.width} 不一致',
    );
  });
}

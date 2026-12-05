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
    final realRect = tester.getRect(
      find.byType(CalendarMonthGridContent).first,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(CalendarCapsuleNav),
        matching: find.text('年'),
      ),
    );

    var sawGhost = false;
    var firstGhostRect = Rect.zero;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final grids = find.byType(CalendarMonthGridContent);
      final year = _effectiveOpacity(tester, find.byType(CalendarYearPane));
      final month = _effectiveOpacity(tester, find.byType(CalendarMonthPane));

      // 源面板不得在 ghost 插入的那一帧被硬切。
      if (i == 1) {
        expect(
          month,
          greaterThan(0.9),
          reason: 'ghost 插入帧源面板被硬切（month=$month），'
              '卡片外观/周条/抓手/日面板会同时消失',
        );
      }

      // 交叉淡变：两面板不透明度之和不得塌到接近 0。
      expect(
        year + month,
        greaterThan(0.5),
        reason: '第 $i 帧两面板同时过淡（year=$year month=$month）',
      );

      if (grids.evaluate().length >= 2) {
        final ghost = tester.widget<CalendarMonthGridContent>(grids.last);
        expect(
          ghost.rowHeight,
          realRowHeight,
          reason: 'ghost rowHeight=${ghost.rowHeight} 与真实 $realRowHeight '
              '不一致，交接必跳',
        );
        // 月→年：ghost 起点（t=0 恒等态）必须就是真实网格区矩形，
        // 终点才是卡片矩形——方向别弄反。
        if (!sawGhost) firstGhostRect = tester.getRect(grids.last);
        sawGhost = true;
      }
    }
    expect(sawGhost, isTrue, reason: '全程未观察到 ghost');
    await tester.pumpAndSettle();

    expect(
      (firstGhostRect.left - realRect.left).abs(),
      lessThan(1.0),
      reason: 'ghost 起点左边界 ${firstGhostRect.left} 与真实网格 '
          '${realRect.left} 不一致——量错了矩形',
    );
    expect(
      (firstGhostRect.height - realRect.height).abs(),
      lessThan(1.0),
      reason: 'ghost 起点高度 ${firstGhostRect.height} 与真实网格 '
          '${realRect.height} 不一致',
    );
  });

  testWidgets('年→月：ghost 与真实网格同参，源面板不硬切，交接连续', (
    tester,
  ) async {
    await _pump(tester, initialTab: 0);

    // 年页此刻没有月网格；取真实 rowHeight 只能等月页布局后。
    await tester.tap(
      find.descendant(
        of: find.byType(CalendarCapsuleNav),
        matching: find.text('月'),
      ),
    );

    var sawGhost = false;
    var ghostRowHeight = -1.0;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final grids = find.byType(CalendarMonthGridContent);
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

      expect(
        year + month,
        greaterThan(0.1),
        reason: '第 $i 帧两面板同时过淡（year=$year month=$month）',
      );

      if (grids.evaluate().length >= 2) {
        sawGhost = true;
        ghostRowHeight = tester
            .widget<CalendarMonthGridContent>(grids.last)
            .rowHeight;
      }
    }
    expect(sawGhost, isTrue, reason: '全程未观察到 ghost');
    await tester.pumpAndSettle();

    // 转场结束后真实月页已可见：其 rowHeight 必须与 ghost 一致。
    final real = tester.widget<CalendarMonthGridContent>(
      find.byType(CalendarMonthGridContent).first,
    );
    expect(
      ghostRowHeight,
      real.rowHeight,
      reason: 'ghost rowHeight=$ghostRowHeight 与真实 ${real.rowHeight} '
          '不一致，交接必跳',
    );
  });
}

// 容器变换（月⇄年）的「无空白帧」守卫。
//
// 根因（曾发生）：tab 瞬跳把源面板平移出屏、目标面板被 _paneFade 置 0，
// 而 ghost 要等 post-frame 量完矩形才插得进来——中间那帧屏幕上什么都没有
// （实测 1 帧，两个方向都有）。修法是 morph 期间把源面板钉在活动位
// （_morphKeepPane），直到 ghost 插入的同一帧再放开。
//
// 判据：任一帧都必须「源面板可见」或「目标面板可见」或「ghost 已插入」。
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

/// 沿祖先链把 Opacity / FadeTransition 相乘，得到面板的有效不透明度。
double _effectiveOpacity(WidgetTester tester, Finder target) {
  final node = target.evaluate().first;
  var opacity = 1.0;
  node.visitAncestorElements((element) {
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

Future<void> _expectNoBlankFrame(
  WidgetTester tester,
  String label,
) async {
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    final grids = find.byType(CalendarMonthGridContent).evaluate().length;
    final yearPane = find.byType(CalendarYearPane);
    final monthPane = find.byType(CalendarMonthPane);
    final year = yearPane.evaluate().isEmpty
        ? 0.0
        : _effectiveOpacity(tester, yearPane);
    final month = monthPane.evaluate().isEmpty
        ? 0.0
        : _effectiveOpacity(tester, monthPane);
    final ghostPresent = grids >= 2;
    expect(
      year > 0.001 || month > 0.001 || ghostPresent,
      isTrue,
      reason:
          '$label 第 $i 帧全屏空白：year=$year month=$month grids=$grids '
          '（源面板已移出、目标面板 opacity=0、ghost 尚未插入）',
    );
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('月→年 morph：不得出现全屏空白帧', (tester) async {
    await _pump(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(CalendarCapsuleNav),
        matching: find.text('年'),
      ),
    );
    await _expectNoBlankFrame(tester, '月→年');
  });

  testWidgets('年→月 morph：不得出现全屏空白帧', (tester) async {
    await _pump(tester, initialTab: 0);
    await tester.tap(
      find.descendant(
        of: find.byType(CalendarCapsuleNav),
        matching: find.text('月'),
      ),
    );
    await _expectNoBlankFrame(tester, '年→月');
  });
}

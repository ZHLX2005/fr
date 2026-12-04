import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_lunar.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_capsule_nav.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_month_pane.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_page.dart';
import 'package:xiaodouzi_fr/core/storage/calendar_store.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite_providers.dart';

/// 日历性能守卫：量的是「每帧 UI 线程开销」（build + layout + paint 录制），
/// 不含 GPU 光栅化——widget test 没有真实光栅化，但 UI 线程掉帧是这台机器上
/// 日历卡顿的主因（逐帧重建子树 + 每帧重算农历）。
///
/// 阈值取宽松值（CI 抖动大），真正的判据是打印出来的数字与改动前对比。
/// 跑：`flutter test test/core/calendar/calendar_perf_test.dart`
class _FakeRepo implements CalendarTaskRepository {
  _FakeRepo() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    for (var d = -3; d <= 10; d++) {
      final day = today.add(Duration(days: d));
      for (var i = 0; i < 3; i++) {
        _tasks.add(
          CalendarTask(
            id: d * 10 + i,
            title: '任务 $d-$i',
            start: day.add(Duration(hours: 9 + i * 2)),
            end: day.add(Duration(hours: 10 + i * 2)),
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
    }
  }

  final List<CalendarTask> _tasks = [];

  @override
  Future<List<CalendarTask>> tasksOnDay(
    DateTime day, {
    bool includeCompleted = true,
  }) async {
    final dayOnly = DateTime(day.year, day.month, day.day);
    final next = dayOnly.add(const Duration(days: 1));
    return _tasks
        .where((t) => !t.start.isBefore(dayOnly) && t.start.isBefore(next))
        .toList();
  }

  @override
  Future<Set<String>> taskDateKeysBetween(
    DateTime start,
    DateTime end, {
    bool includeCompleted = true,
  }) async {
    final out = <String>{};
    for (final t in _tasks) {
      if (!t.start.isBefore(start) && t.start.isBefore(end)) {
        out.add(
          '${t.start.year.toString().padLeft(4, '0')}-'
          '${t.start.month.toString().padLeft(2, '0')}-'
          '${t.start.day.toString().padLeft(2, '0')}',
        );
      }
    }
    return out;
  }

  @override
  Future<CalendarTask> create(CalendarTaskDraft draft) async => _tasks.first;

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

/// 连续 [frames] 帧，每帧先执行 [step] 再 pump 16ms；返回平均每帧毫秒。
Future<double> _avgFrameMs(
  WidgetTester tester,
  int frames,
  Future<void> Function(int i) step,
) async {
  final sw = Stopwatch()..start();
  for (var i = 0; i < frames; i++) {
    await step(i);
    await tester.pump(const Duration(milliseconds: 16));
  }
  sw.stop();
  return sw.elapsedMicroseconds / 1000 / frames;
}

void main() {
  testWidgets('perf：月历纵向拖拽收展（逐帧）', (tester) async {
    await _pump(tester);
    final grid = find.byType(CalendarMonthGridContent).first;
    final gesture = await tester.startGesture(tester.getCenter(grid));
    final ms = await _avgFrameMs(tester, 40, (i) async {
      await gesture.moveBy(const Offset(0, -6));
    });
    await gesture.up();
    await tester.pumpAndSettle();
    // ignore: avoid_print
    print('[perf] 月历收展拖拽 avg = ${ms.toStringAsFixed(2)} ms/frame');
    expect(ms, lessThan(16), reason: '收展拖拽每帧 UI 线程开销过大');
  });

  testWidgets('perf：月历横向翻月轮盘（逐帧）', (tester) async {
    await _pump(tester);
    final grid = find.byType(CalendarMonthGridContent).first;
    final gesture = await tester.startGesture(tester.getCenter(grid));
    final ms = await _avgFrameMs(tester, 40, (i) async {
      await gesture.moveBy(const Offset(-6, 0));
    });
    await gesture.up();
    await tester.pumpAndSettle();
    // ignore: avoid_print
    print('[perf] 横向翻月拖拽 avg = ${ms.toStringAsFixed(2)} ms/frame');
    expect(ms, lessThan(12), reason: '翻月拖拽每帧 UI 线程开销过大');
  });

  testWidgets('perf：页签深度转场（弹簧动画帧）', (tester) async {
    await _pump(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(CalendarCapsuleNav),
        matching: find.text('周'),
      ),
    );
    final ms = await _avgFrameMs(tester, 30, (i) async {});
    await tester.pumpAndSettle();
    // ignore: avoid_print
    print('[perf] 页签转场 avg = ${ms.toStringAsFixed(2)} ms/frame');
    expect(ms, lessThan(16), reason: '页签转场每帧 UI 线程开销过大');
  });

  testWidgets('perf：月→年容器变换（ghost + 年网格错峰）', (tester) async {
    await _pump(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(CalendarCapsuleNav),
        matching: find.text('年'),
      ),
    );
    final ms = await _avgFrameMs(tester, 48, (i) async {});
    await tester.pumpAndSettle();
    // ignore: avoid_print
    print('[perf] 月→年 morph avg = ${ms.toStringAsFixed(2)} ms/frame');
    expect(ms, lessThan(16), reason: '容器变换每帧 UI 线程开销过大');
  });

  testWidgets('perf：年页静止态首帧构建（12 卡 × 42 格）', (tester) async {
    await _pump(tester, initialTab: 0);
    final ms = await _avgFrameMs(tester, 10, (i) async {});
    // ignore: avoid_print
    print('[perf] 年页静止帧 avg = ${ms.toStringAsFixed(2)} ms/frame');
    expect(ms, lessThan(4));
  });

  test('perf：农历换算微基准', () {
    final dates = <DateTime>[
      for (var i = 0; i < 240; i++) DateTime(2026, 1, 1).add(Duration(days: i)),
    ];
    // 预热，避免把首次加载表的开销算进稳态。
    for (final d in dates.take(8)) {
      calendarLunarSubLabel(d);
    }
    final sw = Stopwatch()..start();
    var sink = 0;
    for (var round = 0; round < 20; round++) {
      for (final d in dates) {
        final r = calendarLunarSubLabel(d);
        sink += r == null ? 0 : r.$1.length;
      }
    }
    sw.stop();
    final perCall = sw.elapsedMicroseconds / (20 * dates.length);
    // ignore: avoid_print
    print('[perf] calendarLunarSubLabel = ${perCall.toStringAsFixed(2)} µs/call '
        '(sink=$sink)');
    expect(perCall, lessThan(4), reason: '农历换算单次开销过大（需缓存）');
  });
}

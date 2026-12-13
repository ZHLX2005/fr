// 收展松手的「起点连续性」守卫。
//
// 根因（曾发生）：_onCollapseDrive 只 stop 弹簧、只写 notifier，从不把值
// 同步进 controller。CalendarSpring.to() 用 _controller.value 作弹簧起点，
// 于是松手后的弹簧从「拖拽开始前的旧值」出发——松手瞬间内容先跳回旧值，
// 再完整播一遍到目标，视觉上就是多出一次收起 + 展开。
//
// 纯物理测试抓不到这个 bug（问题在 drive/settle 的衔接，不在弹簧本身），
// 必须走真实手势 + 真实 widget 树。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_month_pane.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_motion.dart';
import 'package:xiaodouzi_fr/core/calendar/presentation/calendar_palette.dart';

/// 与 calendar_page._onCollapseDrive / _onCollapseSettle 逐字一致的宿主。
class _Host extends StatefulWidget {
  const _Host({required this.collapse, required this.events});
  final ValueNotifier<double> collapse;
  final List<String> events;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with TickerProviderStateMixin {
  late final CalendarSpring _spring;

  @override
  void initState() {
    super.initState();
    _spring = CalendarSpring(
      vsync: this,
      description: kCalendarCollapseSpring,
      onUpdate: () => widget.collapse.value = _spring.value,
    );
    _spring.jump(widget.collapse.value);
    widget.collapse.value = _spring.value;
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime(2026, 12, 5);
    return CalendarMonthPane(
      month: DateTime(now.year, now.month, 1),
      selectedDate: now,
      today: now,
      markedDates: const {},
      mondayFirst: true,
      palette: CalendarPalette.of(context),
      collapse: widget.collapse,
      tasks: const <CalendarTask>[],
      loading: false,
      storageAvailable: true,
      onCollapseDrive: (raw) {
        _spring.jump(raw);
        widget.collapse.value = raw;
      },
      onCollapseSettle: (target, velocity, fromDrag) {
        widget.events.add(
          'settle target=$target spring=${_spring.value.toStringAsFixed(5)} '
          'visual=${widget.collapse.value.toStringAsFixed(5)}',
        );
        _spring.to(target, velocity: velocity);
      },
      onFlipCommit: (_) {},
      onSelect: (_) {},
      onToggleTask: (_) {},
      onEditTask: (_) {},
      onTaskMenu: (_, _) {},
      // 与日历页独立路由的 FAB 带几何一致（第 6 轮起只喂带高：滚动尾部
      // 让位用；原 fabBandBottom 随「快速添加」回填逻辑一并移除）。
      fabBandHeight: 88,
    );
  }
}

Future<_HostState> _pumpHost(
  WidgetTester tester,
  ValueNotifier<double> collapse,
  List<String> events,
) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6B7F82)),
        useMaterial3: true,
      ),
      home: Scaffold(
        body: _Host(collapse: collapse, events: events),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<_HostState>(find.byType(_Host));
}

void main() {
  testWidgets('松手瞬间弹簧起点必须等于松手时的视觉值（不得跳回旧值）', (tester) async {
    final collapse = ValueNotifier<double>(0);
    final events = <String>[];
    await _pumpHost(tester, collapse, events);

    final rect = tester.getRect(find.byType(CalendarMonthPane));
    final gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.top + 40),
    );
    for (var i = 0; i < 14; i++) {
      await gesture.moveBy(const Offset(0, 18));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final beforeRelease = collapse.value;
    expect(beforeRelease, greaterThan(0.5), reason: '需要跨过阈值才会吸附展开');

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 16));

    final settle = events.firstWhere((e) => e.startsWith('settle'));
    final spring = double.parse(
      RegExp(r'spring=([-\d.]+)').firstMatch(settle)!.group(1)!,
    );
    // 修复前：spring=0.00000（拖拽开始前的旧值），visual=0.9464。
    expect(
      spring,
      closeTo(beforeRelease, 0.02),
      reason: '弹簧起点必须跟随拖拽；否则松手瞬间内容跳回旧值再播一遍',
    );
  });

  testWidgets('松手后轨迹单调收敛，不得出现第二次完整过渡', (tester) async {
    final collapse = ValueNotifier<double>(0);
    final events = <String>[];
    await _pumpHost(tester, collapse, events);

    final rect = tester.getRect(find.byType(CalendarMonthPane));
    final gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.top + 40),
    );
    for (var i = 0; i < 14; i++) {
      await gesture.moveBy(const Offset(0, 18));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();

    final trace = <double>[collapse.value];
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      trace.add(collapse.value);
    }
    await tester.pumpAndSettle();

    // 修复前的表现：首帧从 0.9464 跳回 0.0000，再从 0 爬到 1 ——
    // 轨迹里会出现「下降」段。
    for (var i = 1; i < trace.length; i++) {
      expect(
        trace[i],
        greaterThanOrEqualTo(trace[i - 1] - 1e-6),
        reason: '第 $i 帧回退：${trace[i - 1]} → ${trace[i]}（重复动效的特征）',
      );
    }
    expect(trace.last, closeTo(1.0, 1e-6), reason: '应收敛到展开态');
  });

  testWidgets('短列表贴内容收尾，面板底边不随 FAB 带位置变化（第 6 轮起无回填）', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final collapse = ValueNotifier<double>(1);
    Future<Rect> pumpPane({double? fabBandHeight}) async {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            // palette 在树内自取：pumpWidget 二次调用时 finder 摸到的
            // Scaffold element 属于旧树，palette 会挂在将死的依赖链上。
            body: Builder(
              builder: (context) => CalendarMonthPane(
                month: DateTime(2026, 12, 1),
                selectedDate: DateTime(2026, 12, 5),
                today: DateTime(2026, 12, 5),
                markedDates: const {},
                mondayFirst: true,
                palette: CalendarPalette.of(context),
                collapse: collapse,
                tasks: const <CalendarTask>[],
                loading: false,
                storageAvailable: true,
                onCollapseDrive: (raw) => collapse.value = raw,
                onCollapseSettle: (_, _, _) {},
                onFlipCommit: (_) {},
                onSelect: (_) {},
                onToggleTask: (_) {},
                onEditTask: (_) {},
                onTaskMenu: (_, _) {},
                fabBandHeight: fabBandHeight ?? 88,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getRect(find.byKey(const ValueKey('calendar.dayPanel')));
    }

    // 短列表（空任务）贴内容收尾，第 5 轮反馈；第 6 轮删掉快速添加行与
    // FAB 带回填逻辑后，面板底边只由内容决定，不随 fabBandHeight 变化。
    final hugPanel = await pumpPane(fabBandHeight: 88);
    final paneBottom = tester.getRect(find.byType(CalendarMonthPane)).bottom;
    expect(
      hugPanel.bottom,
      lessThan(paneBottom - 40),
      reason: '短列表应贴内容收尾（第 5 轮反馈）',
    );

    final tallBandPanel = await pumpPane(fabBandHeight: 200);
    expect(
      tallBandPanel.bottom,
      closeTo(hugPanel.bottom, 0.5),
      reason: '带高只影响滚动尾部让位，不改变贴内容底边',
    );
  });
}

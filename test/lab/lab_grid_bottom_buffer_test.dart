// fr #29：Lab demo 网格滚到最底时，最后一排卡片不贴屏幕底边。
//
// 需求原文：「lab的容器页，我希望它下滑能够有一定的空白缓冲，就是拉到最底，
// 最底的那个它能占到2/3的比例，不要在最底下，因为在最底下手机不好操作。」
//
// 口径：滚到 maxScrollExtent 时，最后一张卡片的下边缘 ≈ **屏幕**高度的 2/3，
// 下方留 1/3 屏空白。缓冲量按屏幕高度比例算（kLabGridBottomBufferRatio），
// 不叠加浮层底栏的占位。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/ui/global/nav/quick_nav_bottom_bar.dart';
import 'package:xiaodouzi_fr/lab/lab_bootstrap.dart';
import 'package:xiaodouzi_fr/lab/lab_container.dart';
import 'package:xiaodouzi_fr/screens/lab/demo_grid/demo_card.dart';
import 'package:xiaodouzi_fr/screens/lab/demo_grid/demo_reveal_grid.dart';
import 'package:xiaodouzi_fr/screens/lab/lab_panel/const_lab_panel.dart';

void main() {
  setUpAll(() {
    // demo 卡片与 provider 走 SharedPreferences；注册表同步注册后才有 demo。
    SharedPreferences.setMockInitialValues({});
    bootstrapLab();
  });

  /// 浮层底栏占位（不含系统 inset）—— 缓冲必须盖过它，最后一排才不会被底栏挡住。
  const barReserve =
      QuickNavBottomBar.barHeight + QuickNavBottomBar.barBottomGap;

  Future<ScrollController> pumpGrid(
    WidgetTester tester,
    List<MapEntry<String, DemoPage>> demos,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DemoScrollRevealGrid(
            demos: demos,
            controller: controller,
            onDemoTap: (_) {},
            physics: const ClampingScrollPhysics(),
          ),
        ),
      ),
    );
    // RevealItem 入场动画 1200ms：有限帧推进到末态（不用 pumpAndSettle）。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump();
    return controller;
  }

  testWidgets('滚到最底：最后一张卡片下边缘 ≈ 屏幕 2/3，下方留 1/3 屏', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = await pumpGrid(tester, demoRegistry.getAll());
    expect(controller.position.maxScrollExtent, greaterThan(0));

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();

    final lastCard = tester.getRect(find.byType(DemoCard).last);
    expect(
      lastCard.bottom,
      moreOrLessEquals(
        844 * (1 - kLabGridBottomBufferRatio),
        epsilon: 1.0,
      ),
      reason: '最后一排应停在视口 2/3 处，而不是贴底',
    );
    expect(844 - lastCard.bottom, greaterThan(barReserve));
  });

  testWidgets('缓冲随屏幕高度等比变化（矮屏也留 1/3）', (tester) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = await pumpGrid(tester, demoRegistry.getAll());
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();

    final lastCard = tester.getRect(find.byType(DemoCard).last);
    expect(lastCard.bottom, moreOrLessEquals(600 * 2 / 3, epsilon: 1.0));
  });

  testWidgets('基准是屏幕高度：网格上方有 AppBar 时最后一排仍停在屏幕 2/3', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 真实 Lab 页的形态：搜索 AppBar 占掉 48，网格视口 < 屏幕高度。
    // 若缓冲按网格视口算，最后一排会落到屏幕约 70% 处 —— 这个用例专门锁住
    // 「按屏幕高度算」这个口径。
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(toolbarHeight: 48, title: const Text('搜索 demo')),
          body: DemoScrollRevealGrid(
            demos: demoRegistry.getAll(),
            controller: controller,
            onDemoTap: (_) {},
            physics: const ClampingScrollPhysics(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump();

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();

    final lastCard = tester.getRect(find.byType(DemoCard).last);
    expect(lastCard.bottom, moreOrLessEquals(844 * 2 / 3, epsilon: 1.0));
  });

  testWidgets('内容不足一屏（过滤后只剩一排）：不产生多余滚动，卡片不贴底', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final few = demoRegistry.getAll().take(3).toList();
    final controller = await pumpGrid(tester, few);

    // 内容不足一屏：不产生滚动，卡片停在顶部，自然不贴底。
    expect(controller.position.maxScrollExtent, 0);
    final lastCard = tester.getRect(find.byType(DemoCard).last);
    expect(lastCard.bottom, lessThan(844 * 2 / 3));
  });
}

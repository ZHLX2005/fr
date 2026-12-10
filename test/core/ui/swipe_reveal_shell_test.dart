import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:xiaodouzi_fr/core/ui/global/swipe_shell/main.dart';

void main() {
  Widget buildShell({
    required SwipeRevealShellController controller,
    ValueChanged<bool>? onOpenChanged,
    SwipeRevealStyle style = const SwipeRevealStyle(),
  }) {
    return MaterialApp(
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.blue),
      home: Scaffold(
        body: SwipeRevealShell(
          controller: controller,
          style: style,
          onOpenChanged: onOpenChanged,
          sideBuilder: (context, controller) => const ColoredBox(
            color: Colors.grey,
            child: Center(child: Text('side')),
          ),
          mainBuilder: (context, controller) => const ColoredBox(
            key: Key('main'),
            color: Colors.white,
            child: Center(child: Text('main')),
          ),
        ),
      ),
    );
  }

  double mainDx(WidgetTester tester) =>
      tester.getTopLeft(find.byKey(const Key('main'))).dx;

  testWidgets('程序化开合：主卡位移到侧栏宽度再回到 0', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));
    expect(mainDx(tester), 0);

    controller.open();
    await tester.pumpAndSettle();
    expect(controller.isOpen, isTrue);
    expect(mainDx(tester), moreOrLessEquals(420, epsilon: 0.5));

    controller.close();
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(mainDx(tester), moreOrLessEquals(0, epsilon: 0.5));
  });

  testWidgets('收起态左滑不认（方向闸门）', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));
    await tester.drag(find.byKey(const Key('main')), const Offset(-300, 0));
    await tester.pumpAndSettle();

    expect(controller.isOpen, isFalse);
    expect(mainDx(tester), 0);
  });

  testWidgets('竖向拖动不认（横向占优闸门）', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));
    await tester.drag(find.byKey(const Key('main')), const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(controller.isOpen, isFalse);
    expect(mainDx(tester), 0);
  });

  testWidgets('收起态右滑越过阈值展开', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));
    await tester.drag(find.byKey(const Key('main')), const Offset(300, 0));
    await tester.pumpAndSettle();

    expect(controller.isOpen, isTrue);
    expect(mainDx(tester), moreOrLessEquals(420, epsilon: 0.5));
  });

  testWidgets('展开态点主卡收起', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));
    controller.open();
    await tester.pumpAndSettle();

    // 展开后主卡中心已移出屏幕；点它可见的左段。
    final mainTopLeft = tester.getTopLeft(find.byKey(const Key('main')));
    await tester.tapAt(mainTopLeft + const Offset(100, 100));
    await tester.pumpAndSettle();

    expect(controller.isOpen, isFalse);
    expect(mainDx(tester), moreOrLessEquals(0, epsilon: 0.5));
  });

  testWidgets('onOpenChanged 随开合触发', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);
    final events = <bool>[];

    await tester.pumpWidget(
      buildShell(controller: controller, onOpenChanged: events.add),
    );
    controller.open();
    await tester.pumpAndSettle();
    controller.close();
    await tester.pumpAndSettle();

    expect(events, [true, false]);
  });

  testWidgets('越界阻尼被控制器 bounds 截断，不触发断言', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    // 0.5 远大于控制器固定上界 0.08；若直接照用会在拖动中触发 bounds 断言。
    await tester.pumpWidget(
      buildShell(
        controller: controller,
        style: const SwipeRevealStyle(maxOverscroll: 0.5),
      ),
    );
    await tester.drag(find.byKey(const Key('main')), const Offset(700, 0));
    await tester.pumpAndSettle();

    expect(controller.isOpen, isTrue);
    expect(mainDx(tester), moreOrLessEquals(420, epsilon: 0.5));
  });

  testWidgets('拖动过程中主卡圆角固定，不随进度变化', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('main'))),
    );

    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    final first = tester
        .widget<ClipRRect>(find.byType(ClipRRect).first)
        .borderRadius;

    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    final second = tester
        .widget<ClipRRect>(find.byType(ClipRRect).first)
        .borderRadius;

    expect(first, second);
    expect(
      first,
      const BorderRadius.horizontal(left: Radius.circular(44)),
    );

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('窄屏：展开后主卡只露出菜单钮一竖条', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));
    controller.open();
    await tester.pumpAndSettle();

    // 侧栏吃掉 390 - 56 = 334，主卡位移 334，右侧只剩 56 宽可见。
    final mainWidth = tester.getSize(find.byKey(const Key('main'))).width;
    final visible = 390 - mainDx(tester);
    expect(visible, moreOrLessEquals(56, epsilon: 0.5));
    expect(mainWidth, moreOrLessEquals(390, epsilon: 0.5));
  });

  testWidgets('宽度增长顺序：先长侧栏到 420，再扩主卡', (tester) async {
    // 500 宽：侧栏 444（500-56）未到 420 上限？444 > 420 → 侧栏 420、主卡 80。
    // 460 宽：460-56=404 < 420 → 侧栏 404、主卡固定 56。
    Future<double> sideWidthAt(double width) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;
      final controller = SwipeRevealShellController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(buildShell(controller: controller));
      controller.open();
      await tester.pumpAndSettle();
      final dx = mainDx(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      return dx;
    }

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 主卡可见宽度在侧栏到顶之前恒为 56。
    expect(await sideWidthAt(400), moreOrLessEquals(344, epsilon: 0.5));
    expect(await sideWidthAt(460), moreOrLessEquals(404, epsilon: 0.5));
    // 侧栏到 420 后，多余宽度才开始给主卡。
    expect(await sideWidthAt(500), moreOrLessEquals(420, epsilon: 0.5));
    expect(await sideWidthAt(900), moreOrLessEquals(420, epsilon: 0.5));
  });

  testWidgets('宽屏：侧栏按 420 上限，右侧全部留给主卡', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));
    controller.open();
    await tester.pumpAndSettle();

    expect(mainDx(tester), moreOrLessEquals(420, epsilon: 0.5));
  });

  testWidgets('展开态主卡变浅：遮罩取表面色而非 scrim', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      buildShell(
        controller: controller,
        style: const SwipeRevealStyle(mainVeilAlpha: 0.2),
      ),
    );
    controller.open();
    await tester.pumpAndSettle();

    // 遮罩是 ColoredBox 且颜色为 surface（变浅），不是 scrim（变暗）。
    final scheme = Theme.of(tester.element(find.byKey(const Key('main'))))
        .colorScheme;
    final veil = tester
        .widgetList<ColoredBox>(find.byType(ColoredBox))
        .where((box) => box.color.a > 0 && box.color.a < 0.5)
        .toList();
    expect(veil, isNotEmpty);
    expect(veil.first.color, scheme.surface.withValues(alpha: 0.2));
  });

  testWidgets('展开态主卡带抬升投影，收起态无投影', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(buildShell(controller: controller));

    BoxDecoration mainDecoration() {
      final container = tester.widget<Container>(
        find
            .ancestor(
              of: find.byKey(const Key('main')),
              matching: find.byType(Container),
            )
            .first,
      );
      return container.decoration! as BoxDecoration;
    }

    expect(mainDecoration().boxShadow, isNull);

    controller.open();
    await tester.pumpAndSettle();

    final shadows = mainDecoration().boxShadow!;
    expect(shadows, hasLength(2));
    // 两层都向主卡运动的反方向（左侧）投影。
    expect(shadows.every((s) => s.offset.dx < 0), isTrue);
    // 第二层更大更虚，表达抬升。
    expect(shadows[1].blurRadius, greaterThan(shadows[0].blurRadius));
  });

  testWidgets('展开态主卡冻结：内部点击不触发', (tester) async {
    final controller = SwipeRevealShellController();
    addTearDown(controller.dispose);
    var taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.blue),
        home: Scaffold(
          body: SwipeRevealShell(
            controller: controller,
            sideBuilder: (context, controller) => const ColoredBox(
              color: Colors.grey,
              child: Center(child: Text('side')),
            ),
            mainBuilder: (context, controller) => ColoredBox(
              key: const Key('main'),
              color: Colors.white,
              child: Center(
                child: TextButton(
                  onPressed: () => taps++,
                  child: const Text('inner'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    controller.open();
    await tester.pumpAndSettle();
    expect(controller.isOpen, isTrue);

    // 展开态主卡右移 420，只露出右段：在可见区域点内部按钮，不应触发。
    final mainTopLeft = tester.getTopLeft(find.byKey(const Key('main')));
    await tester.tapAt(mainTopLeft + const Offset(120, 120));
    await tester.pumpAndSettle();
    expect(taps, 0);
    // 但点主卡本身会收起。
    expect(controller.isOpen, isFalse);
  });
}
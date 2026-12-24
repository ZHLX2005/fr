// iOS 组件库（lib/core/ui/global/ios）的 widget 测试：
//   · 抽屉：左 ✕ / 标题 / 右 ✓ 的头、✕ 返回 null、✓ 返回结果、禁用态；
//   · 弹出菜单：贴锚点、弹簧入场（中途 scale < 1）、开关行不关菜单、动作行先关后执行；
//   · 圆钮：尺寸 / 点击 / 禁用；返回钮：32 玻璃圆钮 + 返回箭头；
//   · 开关 / 设置卡 / 展开行。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/theme/app_theme.dart';
import 'package:xiaodouzi_fr/core/ui/global/ios/main.dart';
import 'package:xiaodouzi_fr/core/ui/global/nav/main.dart';
import 'package:xiaodouzi_fr/core/ui/global/sheet/main.dart';

Widget _app(Widget home) {
  return MaterialApp(
    theme: AppTheme.getThemeData(AppThemeMode.zen),
    home: home,
  );
}

/// 菜单卡当前的整体缩放（入场动画中途应 < 1）。
double _popoverScale(WidgetTester tester, String label) {
  var scale = 1.0;
  tester.element(find.text(label)).visitAncestorElements((element) {
    final w = element.widget;
    if (w is Transform) {
      scale = w.transform.entry(0, 0);
      return false;
    }
    return true;
  });
  return scale;
}

class _SheetResult {
  String? result = 'unset';
}

/// 泵一个「打开抽屉」的宿主页；抽屉确认时 pop('ok')，关闭时 pop(null)。
Future<_SheetResult> _pumpSheetHarness(
  WidgetTester tester, {
  required bool confirmEnabled,
}) async {
  final result = _SheetResult();
  late BuildContext harnessContext;
  await tester.pumpWidget(
    _app(
      Builder(
        builder: (context) {
          harnessContext = context;
          return Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result.result = await showIosSheet<String>(
                    context: harnessContext,
                    builder: (sheetContext) => IosSheet(
                      title: '新建',
                      fillHeight: false,
                      onConfirm: confirmEnabled
                          ? () => Navigator.of(sheetContext).pop('ok')
                          : null,
                      child: const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('正文'),
                      ),
                    ),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          );
        },
      ),
    ),
  );
  return result;
}

void main() {
  group('IosCircleButton', () {
    testWidgets('中性 / 强调两色圆钮：尺寸 44、点击触发、禁用不触发', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Row(
              children: [
                IosCircleButton(
                  icon: Icons.close_rounded,
                  tooltip: '关闭',
                  onTap: () => taps++,
                ),
                IosCircleButton(
                  icon: Icons.check_rounded,
                  variant: IosCircleButtonVariant.accent,
                  onTap: () => taps++,
                ),
                const IosCircleButton(icon: Icons.close_rounded, onTap: null),
              ],
            ),
          ),
        ),
      );

      expect(
        tester.getSize(find.byType(IosCircleButton).first),
        const Size(44, 44),
      );
      expect(find.byTooltip('关闭'), findsOneWidget);

      await tester.tap(find.byType(IosCircleButton).at(0));
      await tester.tap(find.byType(IosCircleButton).at(1));
      await tester.tap(find.byType(IosCircleButton).at(2));
      expect(taps, 2, reason: '禁用态的圆钮不响应点击');
    });

    /// 取圆钮本体的装饰（尺寸容器那一层，不含图标与高光画笔）。
    BoxDecoration decorationOf(WidgetTester tester, int index) {
      final container = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(IosCircleButton).at(index),
              matching: find.byType(Container),
            )
            .first,
      );
      return container.decoration! as BoxDecoration;
    }

    testWidgets('扁平线条感：浅细线描边，无渐变 / 无投影 / 无高光画笔', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Row(
              children: [
                IosCircleButton(icon: Icons.close_rounded, onTap: () {}),
                IosCircleButton(
                  icon: Icons.check_rounded,
                  variant: IosCircleButtonVariant.accent,
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      );

      final cs = AppTheme.getThemeData(AppThemeMode.zen).colorScheme;
      for (var i = 0; i < 2; i++) {
        final decoration = decorationOf(tester, i);
        expect(decoration.gradient, isNull, reason: '不要渐变（第 $i 颗）');
        expect(
          decoration.boxShadow == null || decoration.boxShadow!.isEmpty,
          isTrue,
          reason: '不要投影（第 $i 颗）',
        );
        expect(decoration.color, cs.surface, reason: '纯色底（第 $i 颗）');
        final border = decoration.border! as Border;
        expect(border.top.width, 1, reason: '1dp 浅线描边（第 $i 颗）');
        expect(border.top.color.a, lessThan(1.0), reason: '浅线而非实黑（第 $i 颗）');
      }

      // 不再画顶部高光弧；也不引入 BackdropFilter。
      expect(
        find.descendant(
          of: find.byType(IosCircleButton),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
        reason: '扁平线条风格没有高光画笔',
      );
      expect(
        find.descendant(
          of: find.byType(IosCircleButton),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
        reason: '头部背后没有内容，模糊只会每帧多一次离屏合成',
      );
    });

    testWidgets('描边圆钮：默认 44×44、iconSize 20', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: IosCircleButton(
                icon: Icons.check_rounded,
                variant: IosCircleButtonVariant.accent,
                onTap: () {},
              ),
            ),
          ),
        ),
      );

      expect(
        tester.getSize(find.byType(IosCircleButton)),
        const Size(44, 44),
      );
      expect(
        tester.getSize(find.byIcon(Icons.check_rounded)),
        const Size(20, 20),
        reason: 'iconSize 默认仍是 20',
      );
    });

    testWidgets('禁用态：描边与图标一起变淡（仍能区分中性 / 强调）', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Row(
              children: [
                IosCircleButton(icon: Icons.close_rounded, onTap: () {}),
                const IosCircleButton(
                  icon: Icons.close_rounded,
                  onTap: null,
                ),
                IosCircleButton(
                  icon: Icons.check_rounded,
                  variant: IosCircleButtonVariant.accent,
                  onTap: () {},
                ),
                const IosCircleButton(
                  icon: Icons.check_rounded,
                  variant: IosCircleButtonVariant.accent,
                  onTap: null,
                ),
              ],
            ),
          ),
        ),
      );

      Border borderOf(int index) =>
          decorationOf(tester, index).border! as Border;
      Color iconOf(int index) => tester
          .widget<Icon>(
            find.descendant(
              of: find.byType(IosCircleButton).at(index),
              matching: find.byType(Icon),
            ),
          )
          .color!;

      // 中性 / 强调的禁用态描边都比启用态更淡。
      expect(borderOf(1).top.color.a, lessThan(borderOf(0).top.color.a));
      expect(borderOf(3).top.color.a, lessThan(borderOf(2).top.color.a));

      // 图标也一起变淡。
      expect(iconOf(1).a, lessThan(iconOf(0).a), reason: '中性禁用图标更淡');
      expect(iconOf(3).a, lessThan(iconOf(2).a), reason: '强调禁用图标更淡');
      // 强调启用态图标用主题色，中性用中性色。
      final cs = AppTheme.getThemeData(AppThemeMode.zen).colorScheme;
      expect(iconOf(2), cs.primary);
      expect(iconOf(0), cs.onSurface);
    });
  });

  group('IosBackButton', () {
    testWidgets('左上角圆形返回钮：32 玻璃圆钮 + 返回箭头，点击可返回', (tester) async {
      var backs = 0;
      await tester.pumpWidget(
        _app(Scaffold(body: AppNavBar.compact(onBack: () => backs++))),
      );

      expect(find.byTooltip('返回'), findsOneWidget);
      final size = tester.getSize(find.byType(IosBackButton));
      expect(size, const Size(kIosBackButtonSize, kIosBackButtonSize));
      expect(find.byIcon(Icons.arrow_back_ios_new), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
      expect(backs, 1);
    });
  });

  group('IosSwitch', () {
    testWidgets('点一下切换', (tester) async {
      var value = false;
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Center(
                child: IosSwitch(
                  value: value,
                  onChanged: (v) => setState(() => value = v),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(IosSwitch));
      await tester.pumpAndSettle();
      expect(value, isTrue);
    });
  });

  group('IosSettingsCard', () {
    testWidgets('行间自动插发丝分隔线；展开行回调', (tester) async {
      var expanded = false;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: StatefulBuilder(
                  builder: (context, setState) => IosSettingsCard(
                    children: [
                      const IosSettingsRow(label: '全天任务'),
                      IosDisclosureRow(
                        label: '更多设置',
                        expanded: expanded,
                        onTap: () => setState(() => expanded = !expanded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(IosSettingsDivider), findsOneWidget);

      await tester.tap(find.text('更多设置'));
      await tester.pumpAndSettle();
      expect(expanded, isTrue);
    });
  });

  group('IosSheet', () {
    /// 抽屉卡面本体：最外层的 DecoratedBox（圆角 / 投影 / 贴边都在这一层）。
    DecoratedBox cardBox(WidgetTester tester) => tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(BaseSheetScaffold),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );

    testWidgets('底部连通屏幕底边：左右底三条边贴屏、只圆上角、无投影', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await _pumpSheetHarness(tester, confirmEnabled: true);
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      final rect = tester.getRect(find.byType(BaseSheetScaffold));
      expect(rect.left, moreOrLessEquals(0, epsilon: 0.5));
      expect(rect.right, moreOrLessEquals(390, epsilon: 0.5));
      final card = tester.getRect(
        find
            .descendant(
              of: find.byType(BaseSheetScaffold),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(card.left, moreOrLessEquals(0, epsilon: 0.5), reason: '左边贴屏');
      expect(card.right, moreOrLessEquals(390, epsilon: 0.5), reason: '右边贴屏');
      expect(card.bottom, moreOrLessEquals(844, epsilon: 0.5), reason: '底边连通屏幕底部');

      final decoration = cardBox(tester).decoration as BoxDecoration;
      expect(
        decoration.borderRadius,
        BorderRadius.vertical(top: Radius.circular(28)),
        reason: '只圆上角（底角贴底不圆）',
      );
      expect(
        decoration.boxShadow == null || decoration.boxShadow!.isEmpty,
        isTrue,
        reason: '通栏贴底不画浮卡投影',
      );
    });

    testWidgets('fillHeight 抽屉撑到 heightFactor 屏高，底边仍贴屏', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      late BuildContext harnessContext;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) {
              harnessContext = context;
              return Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showIosSheet<void>(
                      context: harnessContext,
                      builder: (_) => IosSheet(
                        title: '编排',
                        heightFactor: 0.6,
                        onConfirm: () {},
                        child: ListView(
                          children: const [Text('正文')],
                        ),
                      ),
                    ),
                    child: const Text('打开'),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      final card = tester.getRect(
        find
            .descendant(
              of: find.byType(BaseSheetScaffold),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(card.height, moreOrLessEquals(844 * 0.6, epsilon: 0.5));
      expect(card.bottom, moreOrLessEquals(844, epsilon: 0.5));
      expect(card.top, moreOrLessEquals(844 * 0.4, epsilon: 0.5));
    });

    testWidgets('头是「左 ✕ / 标题 / 右 ✓」，✓ 在头部而不在底部', (tester) async {
      final harness = await _pumpSheetHarness(tester, confirmEnabled: true);
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('新建'), findsOneWidget);
      final closeRect = tester.getRect(find.byKey(kIosSheetCloseKey));
      final titleRect = tester.getRect(find.text('新建'));
      final confirmRect = tester.getRect(find.byKey(kIosSheetConfirmKey));
      expect(closeRect.center.dx, lessThan(titleRect.center.dx));
      expect(titleRect.center.dx, lessThan(confirmRect.center.dx));
      final bodyRect = tester.getRect(find.text('正文'));
      expect(
        confirmRect.bottom,
        lessThan(bodyRect.top),
        reason: '确认钮在头部，正文里没有保存按钮',
      );

      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();
      expect(find.text('新建'), findsNothing);
      expect(harness.result, 'ok');
    });

    testWidgets('点 ✕ 关闭：pop null', (tester) async {
      final harness = await _pumpSheetHarness(tester, confirmEnabled: true);
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(kIosSheetCloseKey));
      await tester.pumpAndSettle();
      expect(find.text('新建'), findsNothing);
      expect(harness.result, isNull);
    });

    testWidgets('onConfirm 为 null 时 ✓ 禁用：点了不关、不返回', (tester) async {
      final harness = await _pumpSheetHarness(tester, confirmEnabled: false);
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(kIosSheetConfirmKey));
      await tester.pumpAndSettle();
      expect(find.text('新建'), findsOneWidget);
      expect(harness.result, 'unset', reason: '抽屉还没关，Future 不应完成');
    });
  });

  group('showIosPopover', () {
    testWidgets('贴锚点弹出、弹簧入场；开关行不关菜单、动作行先关后执行', (tester) async {
      var fired = 0;
      final toggles = <bool>[];
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 60, right: 16),
                child: Builder(
                  builder: (anchorContext) => ElevatedButton(
                    onPressed: () => showIosPopover(
                      context: anchorContext,
                      anchorContext: anchorContext,
                      items: [
                        IosPopoverItem(
                          icon: Icons.edit_outlined,
                          label: '编辑',
                          onTap: () => fired++,
                        ),
                        IosPopoverItem(
                          icon: Icons.check_circle_outline,
                          label: '显示已完成',
                          switchValue: false,
                          onSwitchChanged: toggles.add,
                        ),
                      ],
                    ),
                    child: const Text('菜单'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final anchorRect = tester.getRect(find.text('菜单'));
      await tester.tap(find.text('菜单'));
      await tester.pump();
      // 入场动画刚开始：卡片已在树上但还没长到原尺寸。
      expect(find.text('编辑'), findsOneWidget);
      final mid = _popoverScale(tester, '编辑');
      expect(mid, lessThan(1.0), reason: '入场中途应处于放大过程中');
      await tester.pump(const Duration(milliseconds: 60));
      expect(_popoverScale(tester, '编辑'), greaterThan(mid));
      await tester.pumpAndSettle();
      expect(_popoverScale(tester, '编辑'), moreOrLessEquals(1.0, epsilon: 0.01));

      // 右上角锚点：卡片贴锚点下方、右对齐。
      final cardRect = tester.getRect(find.text('编辑'));
      expect(cardRect.top, greaterThan(anchorRect.bottom - 1));
      expect(cardRect.right, greaterThan(anchorRect.right - 80));

      // 开关行：点了菜单不关。
      await tester.tap(find.text('显示已完成'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('显示已完成'), findsOneWidget);
      expect(toggles, [true]);

      // 动作行：关菜单后再执行。
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      expect(find.text('编辑'), findsNothing);
      expect(fired, 1);
    });
  });
}

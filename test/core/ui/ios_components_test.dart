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

    testWidgets('材质：竖向渐变（顶亮底暗）+ 外投影 + 顶部发丝高光；不用毛玻璃', (tester) async {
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

      for (var i = 0; i < 2; i++) {
        final decoration = decorationOf(tester, i);
        final gradient = decoration.gradient! as LinearGradient;
        expect(gradient.begin, Alignment.topCenter);
        expect(gradient.end, Alignment.bottomCenter);
        expect(
          gradient.colors.first.computeLuminance(),
          greaterThan(gradient.colors.last.computeLuminance()),
          reason: '顶部应比底部亮（第 $i 颗）',
        );
        expect(
          decoration.boxShadow,
          isNotEmpty,
          reason: '要有柔和外投影（第 $i 颗）',
        );
        // 强调钮纯色饼感来自「无描边 + 单色」，现在两者都不是单色。
        expect(
          decoration.color,
          isNull,
          reason: '底色改由渐变承担（第 $i 颗）',
        );
      }

      // 顶部发丝高光：每颗钮一份画笔，且不引入 BackdropFilter（重绘成本）。
      expect(find.byType(CustomPaint), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(IosCircleButton),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
        reason: '头部背后没有内容，模糊只会每帧多一次离屏合成',
      );
    });

    testWidgets('顶部发丝高光铺满整颗钮（不是缩在图标大小的小方框里）', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              // 强调钮无描边，画布正好等于钮尺寸；中性钮有 1dp 描边，画布
              // 是 42（描边内缩），同样远大于 20 的图标。
              child: IosCircleButton(
                icon: Icons.check_rounded,
                variant: IosCircleButtonVariant.accent,
                onTap: () {},
              ),
            ),
          ),
        ),
      );

      final highlight = find.descendant(
        of: find.byType(IosCircleButton),
        matching: find.byType(CustomPaint),
      );
      final highlightSize = tester.getSize(highlight.first);
      expect(
        highlightSize,
        const Size(44, 44),
        reason: '高光画布应铺满 44×44 的圆，弧才沿圆周走',
      );
      expect(
        tester.getSize(find.byIcon(Icons.check_rounded)),
        const Size(20, 20),
        reason: 'iconSize 默认仍是 20',
      );
    });

    testWidgets('禁用态：底色与图标一起变淡，且仍是渐变圆钮', (tester) async {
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

      Color topOf(int index) =>
          (decorationOf(tester, index).gradient! as LinearGradient).colors.first;

      final cs = AppTheme.getThemeData(AppThemeMode.zen).colorScheme;
      final surfaceLum = cs.surface.computeLuminance();

      // 中性：启用态是 surface 掺一点 onSurface；禁用态必须更靠近 surface。
      final neutralEnabled = topOf(0);
      final neutralDisabled = topOf(1);
      expect(
        (neutralDisabled.computeLuminance() - surfaceLum).abs(),
        lessThan((neutralEnabled.computeLuminance() - surfaceLum).abs()),
        reason: '禁用态中性底应更贴近 surface（即更淡），而不是更深',
      );

      // 强调：实心 primary → 淡淡一层 primary 掺色。
      final accentEnabled = topOf(2);
      final accentDisabled = topOf(3);
      expect(
        (accentDisabled.computeLuminance() - surfaceLum).abs(),
        lessThan((accentEnabled.computeLuminance() - surfaceLum).abs()),
        reason: '禁用态强调底应从实心退回近乎 surface',
      );

      final enabledIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byType(IosCircleButton).at(0),
          matching: find.byType(Icon),
        ),
      );
      final disabledIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byType(IosCircleButton).at(1),
          matching: find.byType(Icon),
        ),
      );
      expect(
        disabledIcon.color!.a,
        lessThan(enabledIcon.color!.a),
        reason: '禁用态图标也应一起变淡',
      );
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

// 设置页彩蛋菜单页的守卫测试。
//
// 守三件事（#113 起：连点 5 次 → 单击、去弹窗 → 整页）：
//   1. 页头 fr 品牌 lockup 单击即进入彩蛋菜单页（不再弹窗）；
//   2. 菜单页为整页形态（FR 品牌 lockup + 「彩蛋菜单」+「人物小谱」菜单行）；
//   3. 点「人物小谱」菜单行进入人物小谱页，左上角返回钮回到设置页。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/nav/nav_pins_notifier.dart';
import 'package:xiaodouzi_fr/screens/easter_egg/character_profile_page.dart';
import 'package:xiaodouzi_fr/screens/easter_egg/easter_egg_menu_page.dart';
import 'package:xiaodouzi_fr/screens/settings/app_settings_page.dart';
import 'package:xiaodouzi_fr/screens/settings/const_settings.dart';

Future<void> _pumpSettings(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: AppSettingsPage()),
    ),
  );
  await container.read(navPinsProvider.notifier).setPins([
    'core-games',
    'core-lab',
    'core-theme',
  ]);
  await tester.pumpAndSettle();
}

Future<void> _openEasterEgg(WidgetTester tester) async {
  await tester.tap(find.byKey(kSettingsBrandArtKey));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('单击页头 fr 图标直接进入彩蛋菜单页（整页、无弹窗）', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _pumpSettings(tester, container);

    await tester.tap(find.byKey(kSettingsBrandArtKey));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(kEasterEggMenuPageKey), findsOneWidget);
    expect(find.text('彩蛋菜单'), findsOneWidget);
    expect(find.text('人物小谱'), findsOneWidget);
    expect(find.byKey(kEasterEggProfileItemKey), findsOneWidget);
  });

  testWidgets('点击「人物小谱」菜单行进入人物小谱页', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _pumpSettings(tester, container);
    await _openEasterEgg(tester);
    expect(find.byKey(kEasterEggProfileItemKey), findsOneWidget);

    await tester.tap(find.byKey(kEasterEggProfileItemKey));
    // 人物小谱页的 rive 加载后会持续播放动画，pumpAndSettle 不收敛，用定点 pump。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    // 桌面 flutter_test 环境没有 rive_native.dll（真机走 Factory.flutter，
    // 不受影响）；这里只验证导航，吞掉唯一这个环境异常。
    final error = tester.takeException();
    if (error != null && !error.toString().contains('rive_native.dll')) {
      throw error;
    }
    expect(find.byType(CharacterProfilePage), findsOneWidget);
    expect(find.byKey(kEasterEggMenuPageKey), findsNothing);
  });

  testWidgets('左上角返回按钮返回设置页', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _pumpSettings(tester, container);
    await _openEasterEgg(tester);

    expect(find.byKey(kEasterEggMenuPageKey), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(kEasterEggMenuPageKey), findsNothing);
    expect(find.byKey(kSettingsBrandArtKey), findsOneWidget);
  });
}

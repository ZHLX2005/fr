// 设置页彩蛋菜单的守卫测试。
//
// 守三件事：
//   1. 页头 fr 品牌 lockup 连点 5 次才唤起菜单（4 次不弹）；
//   2. 菜单为 FR 品牌风格浮卡（豆荚 lockup + 「人物小谱」菜单行）；
//   3. 点菜单行能进入彩蛋页 CharacterProfilePage。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/nav/nav_pins_notifier.dart';
import 'package:xiaodouzi_fr/screens/profile/character_profile_page.dart';
import 'package:xiaodouzi_fr/screens/profile/easter_egg_menu_sheet.dart';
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
    'core-profile',
    'core-games',
    'core-lab',
  ]);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('连点页头 fr 图标 4 次不弹，第 5 次唤起彩蛋菜单', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _pumpSettings(tester, container);

    for (var i = 0; i < kSettingsEasterEggTapCount - 1; i++) {
      await tester.tap(find.byKey(kSettingsBrandArtKey));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(find.byKey(kEasterEggMenuSheetKey), findsNothing);

    await tester.tap(find.byKey(kSettingsBrandArtKey));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(kEasterEggMenuSheetKey), findsOneWidget);
    expect(find.text('彩蛋菜单'), findsOneWidget);
    expect(find.text('人物小谱'), findsOneWidget);
    expect(find.byKey(kEasterEggProfileTileKey), findsOneWidget);
  });

  testWidgets('点击「人物小谱」菜单行进入彩蛋页', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _pumpSettings(tester, container);

    for (var i = 0; i < kSettingsEasterEggTapCount; i++) {
      await tester.tap(find.byKey(kSettingsBrandArtKey));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(find.byKey(kEasterEggProfileTileKey), findsOneWidget);

    await tester.tap(find.byKey(kEasterEggProfileTileKey));
    // 彩蛋页的 FutureBuilder 在等待态有无限旋转的进度圈，不能 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    // 桌面 flutter_test 环境没有 rive_native.dll（真机走 Factory.flutter，
    // 不受影响）；这里只验证导航，吞掉唯一这个环境异常。
    final error = tester.takeException();
    if (error != null && !error.toString().contains('rive_native.dll')) {
      throw error;
    }
    expect(find.byType(CharacterProfilePage), findsOneWidget);
    expect(find.byKey(kEasterEggMenuSheetKey), findsNothing);
  });
}

// 设置页页头品牌图形（豆荚）的守卫测试。
//
// 守两件事：
//   1. 页头不再显示「设置」二字，改为豆荚图形（用户明确要求去掉文字）；
//   2. 图形默认**静止**，只有被点按时才播一轮，播完回到静止 ——
//      这是「专业软件不在首页放会动的 SVG」的落地约束，别退回到自动循环播放。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/nav/nav_pins_notifier.dart';
import 'package:xiaodouzi_fr/core/ui/brand/pea_pod_art.dart';
import 'package:xiaodouzi_fr/core/ui/brand/pea_pod_palette.dart';
import 'package:xiaodouzi_fr/screens/settings/app_settings_page.dart';
import 'package:xiaodouzi_fr/screens/settings/const_settings.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('豆荚默认静止，点按播一轮后回到静止', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PeaPodArt(
              key: const Key('pod'),
              palette: PeaPodPalette.mint,
              size: 44,
            ),
          ),
        ),
      ),
    );

    // 挂载后没有任何 ticker 在跑 —— 静止帧
    expect(tester.hasRunningAnimations, isFalse);

    await tester.tap(find.byKey(const Key('pod')));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);

    // 播到终态：jelly 与 pop 的关键帧在 0/1 处相同，所以「播完」= 静止姿势
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('autoPlay = true 时挂载即播（保留自动播放能力）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PeaPodArt(
              palette: PeaPodPalette.mint,
              size: 44,
              autoPlay: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('设置页页头：无「设置」文字，有豆荚图形，点按可播', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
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

    expect(tester.takeException(), isNull);
    // 标题文字已去掉
    expect(find.text('设置'), findsNothing);
    // 取而代之是豆荚图形
    expect(find.byKey(kSettingsBrandArtKey), findsOneWidget);
    // 无障碍标签仍然声明这是「设置」页
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '设置',
      ),
      findsOneWidget,
    );
    // 默认静止
    expect(tester.hasRunningAnimations, isFalse);

    await tester.tap(find.byKey(kSettingsBrandArtKey));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);

    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });
}

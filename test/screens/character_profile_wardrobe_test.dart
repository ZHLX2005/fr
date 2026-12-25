// 小豆子衣柜自由搭配（#124r5：单 outfit 预设 → 三槽任意组合）验证：
// 入口恒在、旧 riv（无 clothes/hat/accessory 属性）优雅停用不报错；换带
// 三槽属性的新 riv 后同一测试自动升级为面板选档断言（写 VM + 落盘）。
// 纯 store 测试（持久化往返 / 越界夹取 / 旧键迁移）不依赖 rive，无 skip 闸门。
//
// widget 测试需要 rive_native.dll 才能解码 douzi.riv：
//   复制 <pub cache>/rive_native-*/windows/bin/lib/release/rive_native.dll
//   到 仓库根/windows/bin/lib/debug/rive_native.dll 并带 FLUTTER_TEST=true 运行。
// 缺 dll 时 widget 测试自动跳过（同 character_profile_pet_test.dart）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rive/rive.dart' as rive;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xiaodouzi_fr/screens/profile/character_profile_page.dart';
import 'package:xiaodouzi_fr/screens/profile/douzi_wardrobe.dart';

bool _hasRiveNative() {
  if (Platform.isWindows) {
    return File('windows/bin/lib/debug/rive_native.dll').existsSync();
  }
  return true;
}

/// 加载彩蛋页并等 douzi.riv 解码完成，返回捕获的 VM 实例
/// （同 character_profile_pet_test 的 _pumpLoadedPage）。
Future<rive.ViewModelInstance> _pumpLoadedPage(WidgetTester tester) async {
  rive.ViewModelInstance? vm;
  await tester.runAsync(() async {
    await tester.pumpWidget(MaterialApp(
      home: CharacterProfilePage(onViewModel: (v) => vm = v),
    ));
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(deadline) &&
        find
            .byType(rive.RiveWidget, skipOffstage: false)
            .evaluate()
            .isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
    expect(
      find.byType(rive.RiveWidget, skipOffstage: false),
      findsOneWidget,
      reason: 'douzi.riv 应在 15s 内完成解码加载',
    );
  });
  await tester.pump();
  expect(vm, isNotNull, reason: 'onViewModel 应已回调（VM 实例就绪）');
  return vm!;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('wardrobe: entry visible, degrades on riv without slots', (
    tester,
  ) async {
    final vm = await _pumpLoadedPage(tester);
    final clothes = vm.number('clothes');

    expect(
      find.byKey(kDouziWardrobeKey),
      findsOneWidget,
      reason: '衣柜入口应恒在（左侧功能按钮区）',
    );

    if (clothes == null) {
      // 12-23 runtime riv（无三槽属性）：停用——点击不报错、不弹面板、
      // 页面继续存活（#110/#117 先例：缺属性则链停用）。
      await tester.tap(find.byKey(kDouziWardrobeKey), warnIfMissed: false);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '停用点击不应抛错');
      expect(find.byType(rive.RiveWidget, skipOffstage: false), findsOneWidget);
    } else {
      // 新 riv（带三槽属性）：点入口弹面板，点「圣诞毛衣」芯片写 VM。
      // #131r12 起面板内容滚动包裹（三分类芯片超半屏上限），底部芯片
      // 点前先 ensureVisible 滚进可视区。
      expect(clothes.value, 0, reason: '空存储时初始衣服档应为 0（原装裙）');
      // 不能用 pumpAndSettle：RiveWidget 连续动画永不 settle。
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('衣柜自由搭配'), findsOneWidget,
          reason: '点衣柜入口应弹自由搭配面板');
      await tester.ensureVisible(find.text('圣诞毛衣'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('圣诞毛衣'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(clothes.value, 7, reason: '点圣诞毛衣芯片应写 clothes=7');
      await tester.ensureVisible(find.text('草帽'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('草帽'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(vm.number('hat')!.value, 5, reason: '点草帽芯片应写 hat=5');
      await tester.ensureVisible(find.text('围巾'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('围巾'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(vm.number('accessory')!.value, 2, reason: '点围巾芯片应写 accessory=2');
    }
  }, skip: !_hasRiveNative());

  testWidgets('wardrobe: entry sits in left rail at 48dp touch target (133 r5)', (
    tester,
  ) async {
    // #133 第 5 轮：功能钮统一贴左、自上而下竖排；边长 48dp（Material 触摸
    // 目标下限）、左留白 12dp、栏顶 = max(15% 画布高, 安全区+导航让位)。
    // 测试面 800×600 无状态栏，栏顶 = 600*0.15 = 90，左缘 12。
    await _pumpLoadedPage(tester);
    final railButton = find.byKey(kDouziWardrobeKey);

    expect(tester.getSize(railButton), const Size(48, 48),
        reason: '衣柜钮边长应为 48dp（Material 触摸目标下限）');
    final topLeft = tester.getTopLeft(railButton);
    expect(topLeft.dx, 12, reason: '左栏应贴左留白 12dp');
    expect(topLeft.dy, greaterThanOrEqualTo(46),
        reason: '栏顶应让开左上角返回钮（安全区+导航）');
    expect(topLeft.dy, lessThan(200),
        reason: '栏顶应在左侧区上部（~15% 画布高）');
  }, skip: !_hasRiveNative());

  testWidgets('wardrobe: stored slots seed VM on load (new riv only)', (
    tester,
  ) async {
    // 预置三槽（圣诞毛衣 + 圣诞帽 + 墨镜）→ 页面加载后播种进 VM（盘 → VM）。
    // 旧 riv 无属性，只断言页面正常加载（seed 静默丢弃）。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'douzi.clothes': 7,
      'douzi.hat': 3,
      'douzi.accessory': 1,
    });
    final vm = await _pumpLoadedPage(tester);
    final clothes = vm.number('clothes');
    if (clothes != null) {
      expect(clothes.value, 7, reason: '已存衣服档应在加载时播种进 VM');
      expect(vm.number('hat')!.value, 3, reason: '已存帽饰档应播种');
      expect(vm.number('accessory')!.value, 1, reason: '已存配饰档应播种');
    } else {
      expect(
        find.byType(rive.RiveWidget, skipOffstage: false),
        findsOneWidget,
        reason: '旧 riv 播种静默丢弃，页面不受影响',
      );
    }
  }, skip: !_hasRiveNative());

  testWidgets('wardrobe: panel open/close writes VM wardrobeUI (131r12)', (
    tester,
  ) async {
    // #131r12 最小接线：fr 衣柜面板开/关 → rive 根 VM boolean `wardrobeUI`
    // （true=rive 内托盘滑入 / false=滑出，#128 语义）。旧 riv 无此属性时
    // 面板照常开关、写入静默降级（不报错）。
    final vm = await _pumpLoadedPage(tester);
    final wardrobeUI = vm.boolean('wardrobeUI');

    await tester.tap(find.byKey(kDouziWardrobeKey), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('衣柜自由搭配'), findsOneWidget,
        reason: '点衣柜入口应弹自由搭配面板');

    if (wardrobeUI == null) {
      // 12-23 旧 riv：无 wardrobeUI 属性——面板开关不报错即算通过。
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(400, 20));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('衣柜自由搭配'), findsNothing,
          reason: '点 scrim 应关闭面板');
      expect(tester.takeException(), isNull);
    } else {
      expect(wardrobeUI.value, isTrue,
          reason: '面板打开应写 wardrobeUI=true（rive 托盘滑入）');
      // 关面板（点 scrim 外区域）→ whenComplete 写 false。
      await tester.tapAt(const Offset(400, 20));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('衣柜自由搭配'), findsNothing, reason: '面板应已关闭');
      expect(wardrobeUI.value, isFalse,
          reason: '面板关闭应写 wardrobeUI=false（托盘滑出）');
    }
  }, skip: !_hasRiveNative());

  test('wardrobe store: roundtrip, clamps, guards garbage per slot', () async {
    expect(await DouziWardrobeStore.load(), const DouziOutfitSelection(),
        reason: '空存储缺省全 0（原装裙/无帽/无饰）');

    await DouziWardrobeStore.save(
      const DouziOutfitSelection(clothes: 3, hat: 2, accessory: 2),
    );
    expect(
      await DouziWardrobeStore.load(),
      const DouziOutfitSelection(clothes: 3, hat: 2, accessory: 2),
      reason: '三槽往返（贝雷+围巾组合）',
    );

    await DouziWardrobeStore.save(
      const DouziOutfitSelection(clothes: 7, hat: 6, accessory: 1),
    );
    expect(
      await DouziWardrobeStore.load(),
      const DouziOutfitSelection(clothes: 7, hat: 6, accessory: 1),
      reason: '上限档位（圣诞毛衣/蝴蝶结/墨镜）合法',
    );

    // save 是夹取语义：越界值落盘前夹回合法区间（不存垃圾）
    await DouziWardrobeStore.save(
      const DouziOutfitSelection(clothes: 8, hat: 7, accessory: 3),
    );
    expect(
      await DouziWardrobeStore.load(),
      const DouziOutfitSelection(clothes: 7, hat: 6, accessory: 2),
      reason: '超上限各槽夹到最大档',
    );
    await DouziWardrobeStore.save(
      const DouziOutfitSelection(clothes: -1, hat: -3, accessory: -9),
    );
    expect(
      await DouziWardrobeStore.load(),
      const DouziOutfitSelection(),
      reason: '负数夹到 0',
    );
  });

  test('wardrobe store: legacy douzi.outfit migrates to slot combo', () async {
    // #117-#120 旧预设档 → 三槽组合，12 档全量对表。
    const cases = <int, DouziOutfitSelection>{
      0: DouziOutfitSelection(),
      1: DouziOutfitSelection(clothes: 1),
      2: DouziOutfitSelection(clothes: 2),
      3: DouziOutfitSelection(clothes: 3),
      4: DouziOutfitSelection(accessory: 1), // 墨镜
      5: DouziOutfitSelection(clothes: 4), // 连帽衫
      6: DouziOutfitSelection(clothes: 5), // 背带裤
      7: DouziOutfitSelection(clothes: 6), // 海军领
      8: DouziOutfitSelection(hat: 1), // 猫耳
      9: DouziOutfitSelection(hat: 2, accessory: 2), // 贝雷+围巾
      10: DouziOutfitSelection(clothes: 7, hat: 3), // 圣诞套装
      11: DouziOutfitSelection(hat: 4), // 麋鹿角
    };
    for (final entry in cases.entries) {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'douzi.outfit': entry.key,
      });
      final loaded = await DouziWardrobeStore.load();
      expect(loaded, entry.value,
          reason: '旧档 ${entry.key} 应迁移为 ${entry.value}');
      // 迁移后新槽键齐全：再次读取稳定且不再依赖旧键语义。
      expect(await DouziWardrobeStore.load(), entry.value,
          reason: '迁移结果应落盘稳定');
    }
  });

  test('legacyOutfitSelection clamps out-of-range presets', () {
    expect(legacyOutfitSelection(-1), const DouziOutfitSelection());
    expect(legacyOutfitSelection(99), const DouziOutfitSelection());
  });
}

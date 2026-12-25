// 小豆子衣柜自由搭配验证：入口恒在、旧 riv（无 clothes/hat/accessory 属性）
// 优雅停用不报错；换带三槽属性的新 riv 后同一测试自动升级为托盘切换断言
// （#140 r6：按钮写 VM wardrobeUI 切换 rive 内托盘 + VM→盘镜像落盘）。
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

import 'package:xiaodouzi_fr/screens/easter_egg/character_profile_page.dart';
import 'package:xiaodouzi_fr/screens/easter_egg/douzi_wardrobe.dart';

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
      // 旧 runtime riv（无三槽属性）：停用——点击不报错、不展开托盘、
      // 页面继续存活（#110/#117 先例：缺属性则链停用）。
      await tester.tap(find.byKey(kDouziWardrobeKey), warnIfMissed: false);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '停用点击不应抛错');
      expect(find.byType(rive.RiveWidget, skipOffstage: false), findsOneWidget);
    } else {
      // 新 riv（带三槽属性）：点入口 = 切换 rive 内托盘（#140 r6）——
      // 不弹 Flutter 模态面板，写 VM wardrobeUI=true（托盘滑入）。
      final wardrobeUI = vm.boolean('wardrobeUI');
      expect(wardrobeUI, isNotNull, reason: '12-25 riv 应带 wardrobeUI 属性');
      expect(wardrobeUI!.value, isFalse, reason: '初始托盘应收起');
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.pump(const Duration(milliseconds: 400));
      expect(wardrobeUI.value, isTrue,
          reason: '点衣柜入口应写 wardrobeUI=true（rive 托盘滑入）');
      expect(find.text('衣柜自由搭配'), findsNothing,
          reason: '#140 r6 起 Flutter 侧不再有模态衣柜面板');
      // 再点一次收回托盘。
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.pump(const Duration(milliseconds: 400));
      expect(wardrobeUI.value, isFalse, reason: '再点入口应收回托盘');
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

  testWidgets('wardrobe: tray toggle writes VM wardrobeUI (140 r6)', (
    tester,
  ) async {
    // #140 r6：衣柜按钮切换 rive 内托盘——开→wardrobeUI=true（托盘滑入），
    // 再点→false（滑出）；全程无 Flutter 模态面板。旧 riv 无此属性时
    // 点击不报错即算通过（静默降级）。
    final vm = await _pumpLoadedPage(tester);
    final wardrobeUI = vm.boolean('wardrobeUI');

    if (wardrobeUI == null) {
      // 旧 riv：无 wardrobeUI 属性——按钮点击不报错即算通过。
      await tester.tap(find.byKey(kDouziWardrobeKey), warnIfMissed: false);
      await tester.pump();
      expect(tester.takeException(), isNull);
      return;
    }
    expect(wardrobeUI.value, isFalse, reason: '初始托盘应收起');

    // 开
    await tester.tap(find.byKey(kDouziWardrobeKey));
    await tester.pump(const Duration(milliseconds: 400));
    expect(wardrobeUI.value, isTrue,
        reason: '点衣柜入口应写 wardrobeUI=true（rive 托盘滑入）');
    expect(find.text('衣柜自由搭配'), findsNothing,
        reason: '模态底栏面板已删，不应出现');

    // 关
    await tester.tap(find.byKey(kDouziWardrobeKey));
    await tester.pump(const Duration(milliseconds: 500));
    expect(wardrobeUI.value, isFalse, reason: '再点入口应写 wardrobeUI=false');
    expect(tester.takeException(), isNull);
  }, skip: !_hasRiveNative());

  testWidgets('wardrobe: tray pick mirrors VM slots to store (140 r6)', (
    tester,
  ) async {
    // #140 r6：托盘色块点击由 rive 状态机 Listener 自写 VM 三槽（不经过
    // fr 侧 set 系列落盘）——fr 在 attach 时挂三槽 listener，把 VM 变化
    // 镜像回 SharedPreferences。这里模拟托盘点击：直接写 VM 三槽（与
    // rive Listener 写入同路径），断言镜像落盘生效。
    final vm = await _pumpLoadedPage(tester);
    // 加载播种已把空存储（全 0）写回盘上，先记基线再改档。
    expect((await DouziWardrobeStore.load()), const DouziOutfitSelection(),
        reason: '空存储加载后盘上应为全 0 基线');

    // 直接写 VM（托盘 Listener 的等价路径）
    vm.number('clothes')!.value = 3;
    vm.number('hat')!.value = 2;
    vm.number('accessory')!.value = 1;
    // listener 回调经状态机 advance 分发（handleCallbacks）——pump 若干帧
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    final stored = await DouziWardrobeStore.load();
    expect(stored, const DouziOutfitSelection(clothes: 3, hat: 2, accessory: 1),
        reason: '托盘改档（VM 写入）应镜像落盘');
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

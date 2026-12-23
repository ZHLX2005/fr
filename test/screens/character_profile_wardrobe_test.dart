// 小豆子衣柜（#117 建链 / #118 扩 10 档 / #120 扩 12 档+Q弹动效）验证：
// 入口恒在、旧 riv（无 outfit 属性）优雅停用不报错；换带 Outfit 层的
// 新 riv 后同一测试自动升级为循环换装断言（0..11 循环、回卷点 11→0）。
// 纯 store 测试（持久化往返 / 越界归零）不依赖 rive，无 skip 闸门。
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

  testWidgets('wardrobe: entry visible, degrades on riv without outfit', (
    tester,
  ) async {
    final vm = await _pumpLoadedPage(tester);
    final outfit = vm.number('outfit');

    expect(
      find.byKey(kDouziWardrobeKey),
      findsOneWidget,
      reason: '衣柜入口应恒在（左侧功能按钮区）',
    );

    if (outfit == null) {
      // 12-23 runtime riv（无 outfit 属性）：停用——点击不报错、
      // 不抛异常、页面继续存活（#110 drowse 先例：缺属性则链停用）。
      await tester.tap(find.byKey(kDouziWardrobeKey), warnIfMissed: false);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '停用点击不应抛错');
      expect(find.byType(rive.RiveWidget, skipOffstage: false), findsOneWidget);
    } else {
      // 新 riv（带 Outfit 层）：点击循环换装并即时可感。
      expect(outfit.value, 0, reason: '空存储时初始档位应为 0（原装裙）');
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.pump();
      expect(outfit.value, 1, reason: '点击衣柜应从 0 循环到 1');
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.pump();
      expect(outfit.value, 4, reason: '连点三次应到档位 4（墨镜）');
      for (var i = 0; i < 5; i++) {
        await tester.tap(find.byKey(kDouziWardrobeKey));
        await tester.pump();
      }
      expect(outfit.value, 9, reason: '再点五次应到档位 9（贝雷+围巾）');
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.pump();
      expect(outfit.value, 10, reason: '再点应到档位 10（圣诞套装）');
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.pump();
      expect(outfit.value, 11, reason: '再点应到档位 11（麋鹿发箍）');
      await tester.tap(find.byKey(kDouziWardrobeKey));
      await tester.pump();
      expect(outfit.value, 0, reason: '档位 11 再点应回卷到 0');
    }
  }, skip: !_hasRiveNative());

  testWidgets('wardrobe: stored outfit seeds VM on load (new riv only)', (
    tester,
  ) async {
    // 预置档位 2 → 页面加载后播种进 VM（盘 → VM）。旧 riv 无属性，
    // 只断言页面正常加载（seed 静默丢弃）。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'douzi.outfit': 2,
    });
    final vm = await _pumpLoadedPage(tester);
    final outfit = vm.number('outfit');
    if (outfit != null) {
      expect(outfit.value, 2, reason: '已存档位应在加载时播种进 VM');
    } else {
      expect(
        find.byType(rive.RiveWidget, skipOffstage: false),
        findsOneWidget,
        reason: '旧 riv 播种静默丢弃，页面不受影响',
      );
    }
  }, skip: !_hasRiveNative());

  test('wardrobe store: roundtrip, save clamps, load guards garbage', () async {
    expect(await DouziWardrobeStore.load(), 0, reason: '空存储缺省档位 0');

    await DouziWardrobeStore.save(3);
    expect(await DouziWardrobeStore.load(), 3);

    await DouziWardrobeStore.save(9);
    expect(await DouziWardrobeStore.load(), 9, reason: '档位 9（贝雷+围巾）合法');

    await DouziWardrobeStore.save(11);
    expect(await DouziWardrobeStore.load(), 11, reason: '档位 11（麋鹿发箍）合法');

    // save 是夹取语义：越界值落盘前夹回合法区间（不存垃圾）
    await DouziWardrobeStore.save(12);
    expect(await DouziWardrobeStore.load(), 11, reason: '超上限夹到 11');
    await DouziWardrobeStore.save(-1);
    expect(await DouziWardrobeStore.load(), 0, reason: '负数夹到 0');
  });
}

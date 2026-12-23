// 小豆子桌宠行为验证：拖动跟手、松手欠阻尼弹簧回锚（过冲后收敛回零）、
// 抓起表情气泡亮起/放下淡出、原地点按不产生位移。
//
// 需要 rive_native.dll 才能解码 douzi.riv：
//   复制 <pub cache>/rive_native-*/windows/bin/lib/release/rive_native.dll
//   到 仓库根/windows/bin/lib/debug/rive_native.dll 并带 FLUTTER_TEST=true 运行。
// 缺 dll 时自动跳过（避免无原生库的机器上整棵页面构建失败）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rive/rive.dart' as rive;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xiaodouzi_fr/screens/profile/character_profile_page.dart';

bool _hasRiveNative() {
  if (Platform.isWindows) {
    return File('windows/bin/lib/debug/rive_native.dll').existsSync();
  }
  return true;
}

Offset _petTranslation(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find
        .descendant(
          of: find.byKey(kDouziPetPanelKey),
          matching: find.byType(Transform),
        )
        .first,
  );
  final t = transform.transform.getTranslation();
  return Offset(t.x, t.y);
}

double _moodOpacity(WidgetTester tester) {
  return tester.widget<Opacity>(find.byKey(kDouziPetMoodKey)).opacity;
}

/// 加载彩蛋页并等 douzi.riv 解码完成，返回捕获的 VM 实例。
///
/// [onViewModel] 捕获走 CharacterProfilePage 新增的转发参数；
/// 断言 VM 属性（held/drowse/asleep）用。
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
    // 页面收尾走 DouziAffectionBinder.dispose → SharedPreferences 落盘；
    // 缺 mock 时该异步写会掉进下一个测试的 runAsync 区域报错
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('douzi pet: drag follows finger, spring back, tap holds still', (
    tester,
  ) async {
    // 新版 douzi.riv 内嵌 PNG，Factory.flutter 的图片解码是真实异步 IO，
    // 在 testWidgets 的 FakeAsync zone 里永不完成——先用 runAsync 等文件
    // 解码加载完（RiveWidget 出现），后续帧才走 FakeAsync。
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: CharacterProfilePage()));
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
    // RiveWidgetBuilder 异步建 controller
    await tester.pump();

    final pet = find.byKey(kDouziPetPanelKey);
    expect(pet, findsOneWidget);
    final center = tester.getCenter(pet);
    expect(_moodOpacity(tester), 0, reason: '静止时不应显示抓起表情');

    // --- 拖动跟手 ---
    // 注：pan 识别器在首个越界事件上接受竞技场，该事件的 delta 可能被
    // 作为 slop 吞掉，因此 3 次 50px 的位移落在 [100, 150] 区间。
    final gesture = await tester.startGesture(center);
    await tester.pump();
    await gesture.moveBy(const Offset(50, 25));
    await tester.pump();
    await gesture.moveBy(const Offset(50, 25));
    await tester.pump();
    await gesture.moveBy(const Offset(50, 25));
    await tester.pump();

    final midDrag = _petTranslation(tester);
    expect(midDrag.dx, inInclusiveRange(95, 160),
        reason: '拖动应跟手：x 位移 ∈ [100, 150]');
    expect(midDrag.dy, inInclusiveRange(45, 80),
        reason: '拖动应跟手：y 位移 ∈ [50, 75]');
    expect(midDrag.dx, isNot(equals(0)), reason: '横向拖动应跟手，不被其他滚动容器吃掉');

    // --- 抓起表情兜底反馈 ---
    await tester.pump(const Duration(milliseconds: 160));
    expect(_moodOpacity(tester), greaterThan(0.9),
        reason: '抓起后表情气泡应完全亮起');

    // --- 松手弹簧回锚 ---
    await gesture.up();
    var sawOvershoot = false;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      final t = _petTranslation(tester);
      // 过冲：位移越过锚点翻到另一侧
      if (t.dx < -2 || t.dy < -2) sawOvershoot = true;
      if (i > 30) {
        expect(t.dx.abs(), lessThan(30), reason: '1.5s 后应已基本回锚');
        expect(t.dy.abs(), lessThan(30), reason: '1.5s 后应已基本回锚');
      }
    }
    expect(sawOvershoot, isTrue, reason: '欠阻尼弹簧应有过冲回弹');
    expect(_petTranslation(tester).dx.abs(), lessThan(0.5));
    expect(_petTranslation(tester).dy.abs(), lessThan(0.5));
    expect(_moodOpacity(tester), lessThan(0.05),
        reason: '放下后表情气泡应淡出');

    // --- 原地点按不产生位移 ---
    final tapGesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tapGesture.up();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final t = _petTranslation(tester);
    expect(t.dx.abs(), lessThan(0.5), reason: '原地按住不动不应产生位移');
    expect(t.dy.abs(), lessThan(0.5), reason: '原地按住不动不应产生位移');
    expect(_moodOpacity(tester), lessThan(0.05));
  }, skip: !_hasRiveNative());

  testWidgets('douzi pet r18: jitter tap does not stick held (tap = cheer)', (
    tester,
  ) async {
    // 主诉 #1：0.1.11 的按下 listener 是电平触发——按住期间每帧 advance
    // 重写 held=true，松手才清。所以单击期间 held==true 是「预期真值」，
    // 防误触出脸靠状态机 Held 层 Pend 门闩（≥15 帧才出抓取脸，rive 侧
    // E5 探针留证）。这里断言：松手后 held 必须干净复位、不残留。
    final vm = await _pumpLoadedPage(tester);
    final held = vm.boolean('held');
    expect(held, isNotNull);
    final center = tester.getCenter(find.byKey(kDouziPetPanelKey));

    final jitter = await tester.startGesture(center);
    await tester.pump();
    await jitter.moveBy(const Offset(4, 3)); // 远小于 kPanSlop(≈18)
    await tester.pump();
    expect(held!.value, isTrue,
        reason: '按住期间电平触发 listener 应保持 held=true（预期语义）');
    await jitter.up();
    await tester.pump();
    expect(held.value, isFalse, reason: '松手后 held 应立即复位');
    await tester.pump(const Duration(seconds: 2));
    expect(held.value, isFalse, reason: '单击结束后 held 不应卡在 true');
  }, skip: !_hasRiveNative());

  testWidgets('douzi pet r18: real drag writes held, release clears it', (
    tester,
  ) async {
    final vm = await _pumpLoadedPage(tester);
    final held = vm.boolean('held');
    expect(held, isNotNull);
    final center = tester.getCenter(find.byKey(kDouziPetPanelKey));

    final drag = await tester.startGesture(center);
    await tester.pump();
    await drag.moveBy(const Offset(40, 20)); // 越过 slop，pan 接管
    await tester.pump();
    await drag.moveBy(const Offset(30, 15));
    await tester.pump();
    expect(held!.value, isTrue, reason: '真实拖拽应写 held=true');
    await drag.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(held.value, isFalse, reason: '松手应写 held=false');
  }, skip: !_hasRiveNative());

  testWidgets('douzi pet r18: idle sleep chain obeys drowse availability', (
    tester,
  ) async {
    // 主诉 #2：静止 15s 应见 zzz。实现=fr 空闲钟写 VM drowse(12s)/
    // asleep(42s)；旧 riv 无 drowse 时链停用（旧行为），新 riv 落位后
    // 同一测试自动升级为完整断言。
    final vm = await _pumpLoadedPage(tester);
    final held = vm.boolean('held');
    final drowse = vm.boolean('drowse');
    final asleep = vm.boolean('asleep');
    expect(held, isNotNull);
    expect(asleep, isNotNull, reason: 'asleep 属性新旧 riv 都应有');

    // 一次按下-抬起把空闲钟重置进 FakeAsync 时间轴（onLoaded 首个 timer
    // 落在 runAsync 真时区，fake pump 推不动它）
    await tester.tap(find.byKey(kDouziPetPanelKey), warnIfMissed: false);
    await tester.pump();

    if (drowse == null) {
      // 12-22 旧 riv：链停用，跨过两个时限不崩溃、不动 held
      await tester.pump(const Duration(seconds: 13));
      await tester.pump(const Duration(seconds: 30));
      expect(held!.value, isFalse);
    } else {
      await tester.pump(const Duration(seconds: 13));
      expect(drowse.value, isTrue, reason: '静止 12s 后应写 drowse=true（zzz）');
      await tester.pump(const Duration(seconds: 30));
      expect(drowse.value, isFalse, reason: '睡死时 drowse 应被清掉');
      expect(asleep!.value, isTrue, reason: '静止 42s 后应写 asleep=true');
    }
  }, skip: !_hasRiveNative());
}

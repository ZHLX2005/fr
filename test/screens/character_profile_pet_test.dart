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

import 'package:xiaodouzi_fr/screens/easter_egg/character_profile_page.dart';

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

  testWidgets('douzi pet r18: jitter tap stays clean (tap = cheer)', (
    tester,
  ) async {
    // r18 原断言「按住期间 held==true（电平触发预期语义）」在 r22（#116）
    // 复盘时确认为误诊：该 held=true 实由 fr 侧「pan 按下即胜」的
    // _setMood(true) 写入——riv 的 dragStart listener 并不在 4px 微动上
    // 触发。r22 修复（空 onTap 恢复竞技场竞争）后，slop 内单击全程
    // held 保持 false，单击彻底不进拖动态；松手后也不得卡在 true。
    final vm = await _pumpLoadedPage(tester);
    final held = vm.boolean('held');
    expect(held, isNotNull);
    final center = tester.getCenter(find.byKey(kDouziPetPanelKey));

    final jitter = await tester.startGesture(center);
    await tester.pump();
    await jitter.moveBy(const Offset(4, 3)); // 远小于 kPanSlop(≈18)
    await tester.pump();
    expect(
      held!.value,
      isFalse,
      reason: 'slop 内抖动单击不应写 held（r22 修复后单击不进拖动态）',
    );
    await jitter.up();
    await tester.pump();
    expect(held.value, isFalse, reason: '松手后 held 应保持 false');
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

  testWidgets('douzi pet r22: plain tap must not enter drag state', (
    tester,
  ) async {
    // 主诉 #116：单击进拖动态。根因（fr 侧）：#107 单页化删掉翻页容器后
    // pan 识别器成了手势竞技场唯一成员，Flutter 对唯一成员「按下即判胜」，
    // 于是单击也触发 onPanStart（held=true + 抓起柔光 + 嘿咻气泡，真机
    // 手指微位移还会真的拖几像素）。修复：GestureDetector 补空 onTap 让
    // Tap 识别器进竞技场竞争。断言（[_moodOpacity] 即 fr 侧 _grab 抓起
    // 动画，是 pan 是否启动的探针）：零位移按住、slop 内抖动单击期间
    // 抓起反馈恒灭；越过 slop 的真实拖拽照常点亮。
    await _pumpLoadedPage(tester);
    final center = tester.getCenter(find.byKey(kDouziPetPanelKey));

    // --- 零位移按住 ~400ms：不得进入抓起反馈 ---
    final hold = await tester.startGesture(center);
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 17));
      expect(
        _moodOpacity(tester),
        0,
        reason: '零位移按住期间不得点亮抓起反馈（pan 按下即胜已修）',
      );
    }
    await hold.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_moodOpacity(tester), 0, reason: '零位移单击松手后同样不得点亮');

    // --- 4px 抖动（远小于 slop）单击：同样不得进入抓起反馈 ---
    final jitter = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 16));
    await jitter.moveBy(const Offset(4, 3));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 17));
      expect(_moodOpacity(tester), 0, reason: 'slop 内抖动不得点亮抓起反馈');
    }
    await jitter.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_moodOpacity(tester), 0);

    // --- 真实拖拽（越 slop）：抓起反馈照常点亮（不因修复误伤）---
    final drag = await tester.startGesture(center);
    await tester.pump();
    await drag.moveBy(const Offset(50, 25));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      _moodOpacity(tester),
      greaterThan(0.9),
      reason: '真实拖拽应照常点亮抓起表情气泡',
    );
    await drag.up();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_moodOpacity(tester), lessThan(0.05), reason: '放下后表情气泡应淡出');
  }, skip: !_hasRiveNative());

  testWidgets('douzi pet r23: rolling tap (path > slop, net < 24) stays clean', (
    tester,
  ) async {
    // 主诉 #119：r22 补空 onTap 后「单击仍然进拖动态」。r23 探针实测根因：
    // onPanStart 有两条触发路径——累计路径 > panSlop（测试 36px / 真机≈16dp），
    // 或净位移 > touchSlop 逼 Tap 自退后 pan 默认判胜（测试 18px / 真机≈8dp）；
    // 手指在屏上滚动（来回 ±10px）两条都能走到。r23 把「进拖动态」挪到净位移
    // （落点 → 当前位置）≥24px 之后：这里累计 80px、净位移始终 ≤20px，必须
    // 全程不进拖动态（无柔光/气泡、人物不动、held 不写）；随后小步真实拖拽
    // （9px×6，净 54 ≥ 48 即时线，r24 起净 30 已进不了即时线）照常进入。
    final vm = await _pumpLoadedPage(tester);
    final held = vm.boolean('held');
    expect(held, isNotNull);
    final center = tester.getCenter(find.byKey(kDouziPetPanelKey));

    // --- 来回滚动单击：累计路径远超 slop，净位移 < 24 ---
    final roll = await tester.startGesture(center);
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await roll.moveBy(Offset(i.isEven ? 10 : -10, 0));
      await tester.pump(const Duration(milliseconds: 17));
      expect(
        _moodOpacity(tester),
        0,
        reason: '净位移未过门槛的滚动单击不得点亮抓起反馈（第 $i 步）',
      );
      final t = _petTranslation(tester);
      expect(t.dx.abs(), lessThan(0.5), reason: '滚动单击不得拖动人物（第 $i 步）');
      expect(t.dy.abs(), lessThan(0.5), reason: '滚动单击不得拖动人物（第 $i 步）');
      expect(held!.value, isFalse, reason: '滚动单击不得写 held（第 $i 步）');
    }
    await roll.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_moodOpacity(tester), 0, reason: '滚动单击松手后同样不得点亮');
    expect(held!.value, isFalse, reason: '松手后 held 应保持 false');

    // --- 小步真实拖拽（9px×6，净 54 ≥ 48 即时线）：照常进拖动态 ---
    // r24（#123）起 24-36px 的慢拖不再即时生效（点按保护窗 220ms），但
    // 一步甩过 48px 的真实拖拽保持即时进入，且跟手、亮气泡、写 held。
    final drag = await tester.startGesture(center);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(9, 0));
      await tester.pump(const Duration(milliseconds: 17));
    }
    expect(_petTranslation(tester).dx, greaterThan(5), reason: '真实拖拽应跟手');
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      _moodOpacity(tester),
      greaterThan(0.9),
      reason: '净位移过即时线的真实拖拽应照常点亮抓起反馈',
    );
    expect(held.value, isTrue, reason: '真实拖拽应写 held=true');
    await drag.up();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_moodOpacity(tester), lessThan(0.05), reason: '放下后表情气泡应淡出');
    expect(held.value, isFalse, reason: '松手应写 held=false');
  }, skip: !_hasRiveNative());

  testWidgets('douzi pet r24: slide tap stays clean, timed drag enters', (
    tester,
  ) async {
    // 主诉 #123：真机「普通点击」的手指常带 24-36px 滑移，r23 的纯位移
    // 门槛照样放行（模拟器探针实测 ENTER-DRAG + 嘿咻气泡）。r24 修复：
    // 净位移 ≥24 需再按满 220ms 点按保护窗才进拖拽；一步 ≥48px 走即时线。
    // 断言五段：(1) 滑动点按（净位移过 24、按 < 220ms、pan 已认领）经
    // panStart/panUpdate 两处门槛都拒；(2) 按满保护窗后 panStart 过 24
    // → 常规 lane 进入；(2b) 同段再验 panUpdate 半路放行；(3) 一步 48px+
    // 即时 lane；各拖拽松手后回锚、held 复位。
    final vm = await _pumpLoadedPage(tester);
    final held = vm.boolean('held');
    expect(held, isNotNull);
    final center = tester.getCenter(find.byKey(kDouziPetPanelKey));

    // --- (1) 滑动点按：净位移过 24 但按压 < 220ms → 不得进拖拽 ---
    // 3 步累计 41px 逼 pan 认领（测试环境 kPanSlop=36），认领瞬间净位移
    // 28.3 ≥ 24——正是 r23 会误放行的形状，r24 必须全程拒。
    final slide = await tester.startGesture(center);
    await tester.pump();
    await slide.moveBy(const Offset(14, 7)); // net ≈ 15.6
    await tester.pump(const Duration(milliseconds: 17));
    await slide.moveBy(const Offset(14, 7)); // net ≈ 31.3（> 24，时窗未满）
    await tester.pump(const Duration(milliseconds: 17));
    await slide.moveBy(const Offset(0, -10)); // 累计 41 逼 pan 认领，net ≈ 28.3
    await tester.pump(const Duration(milliseconds: 17));
    expect(_moodOpacity(tester), 0, reason: '滑动点按（时窗未满）不得点亮抓起反馈');
    expect(held!.value, isFalse, reason: '滑动点按不得写 held');
    expect(_petTranslation(tester), Offset.zero, reason: '滑动点按不得拖动人物');
    await slide.moveBy(const Offset(4, 2)); // pan 内继续微滑，net ≈ 31
    await tester.pump(const Duration(milliseconds: 17));
    expect(_moodOpacity(tester), 0, reason: '滑动点按 panUpdate 门槛同样要拒');
    expect(_petTranslation(tester), Offset.zero);
    await slide.moveBy(const Offset(-34, -17)); // 滚回落点附近
    await tester.pump(const Duration(milliseconds: 17));
    await slide.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_moodOpacity(tester), 0, reason: '滑动点按松手后同样不得点亮');
    expect(held.value, isFalse, reason: '滑动点按松手后 held 应保持 false');

    // --- (1b) 滑出一小段后按住不动：保护窗到期由 Timer 补判进拖拽 ---
    // 「滑过 24 后没有后续 move 事件」不靠事件驱动也能在窗满瞬间入拖
    // （对齐 r18「按住不动 >250ms 出抓取脸，语义合理」）。
    final hold = await tester.startGesture(center);
    await tester.pump();
    await hold.moveBy(const Offset(14, 7)); // net ≈ 15.6
    await tester.pump(const Duration(milliseconds: 17));
    await hold.moveBy(const Offset(14, 7)); // net ≈ 31.3，时窗未满仍拒
    await tester.pump(const Duration(milliseconds: 17));
    expect(_moodOpacity(tester), 0, reason: '时窗未满不得点亮');
    // FakeAsync 推过保护窗（220ms），tapGuard Timer 到期补判：net 仍 ≥ 24
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      _moodOpacity(tester),
      greaterThan(0.9),
      reason: '滑出后按住不动，时窗满应由到期补判进入拖拽',
    );
    expect(held.value, isTrue, reason: 'tapGuard 进入拖拽应写 held=true');
    await hold.up();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_petTranslation(tester).dx.abs(), lessThan(0.5), reason: '应回锚');
    expect(held.value, isFalse, reason: '松手应写 held=false');

    // --- (2) 常规 lane：按满 220ms 保护窗 + 净位移过 24 → panStart 进入 ---
    final timed = await tester.startGesture(center);
    await tester.pump();
    // 真实时间走满保护窗（_pressClock 是真时钟，FakeAsync pump 推不动）
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 280));
    });
    await timed.moveBy(const Offset(12, 6)); // net ≈ 13.4，位移不足
    await tester.pump(const Duration(milliseconds: 17));
    expect(_moodOpacity(tester), 0, reason: '位移不足 24 时按得再久也不进拖拽');
    await timed.moveBy(const Offset(12, 6)); // net ≈ 26.8 ≥ 24，累计未认领
    await tester.pump(const Duration(milliseconds: 17));
    await timed.moveBy(const Offset(12, 6)); // 累计 40 逼 pan 认领，net ≈ 40
    await tester.pump(const Duration(milliseconds: 17));
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      _moodOpacity(tester),
      greaterThan(0.9),
      reason: '时窗满 + 净位移过 24 应进拖拽（常规 lane）',
    );
    expect(held.value, isTrue, reason: '常规 lane 拖拽应写 held=true');
    await timed.up();
    var sawOvershoot = false;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      final t = _petTranslation(tester);
      if (t.dx < -1 || t.dy < -1) sawOvershoot = true;
    }
    expect(sawOvershoot, isTrue, reason: '松手应有欠阻尼回弹');
    expect(_petTranslation(tester).dx.abs(), lessThan(0.5), reason: '应回锚');
    expect(held.value, isFalse, reason: '松手应写 held=false');

    // --- (2b) 常规 lane 半路放行：panStart 拒后，panUpdate 里过线进入 ---
    // 来回抖使净位移始终 < 24 逼 panStart 拒，随后一步把净位移带过 24。
    final mid = await tester.startGesture(center);
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 280));
    });
    await mid.moveBy(const Offset(14, 0));
    await tester.pump(const Duration(milliseconds: 17));
    await mid.moveBy(const Offset(-14, 0));
    await tester.pump(const Duration(milliseconds: 17));
    await mid.moveBy(const Offset(14, 0)); // 累计 42 逼认领，net ≈ 14 → 拒
    await tester.pump(const Duration(milliseconds: 17));
    expect(_moodOpacity(tester), 0, reason: '净位移不足，panStart 认领也应拒');
    await mid.moveBy(const Offset(14, 0)); // net ≈ 28 ≥ 24 且时窗已满
    await tester.pump(const Duration(milliseconds: 17));
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      _moodOpacity(tester),
      greaterThan(0.9),
      reason: 'panUpdate 半路过线应进拖拽（常规 lane）',
    );
    expect(held.value, isTrue);
    await mid.up();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_petTranslation(tester).dx.abs(), lessThan(0.5), reason: '应回锚');
    expect(held.value, isFalse);

    // --- (3) 即时 lane：一步 ≥ 48px，无视时窗立即进拖拽 ---
    final yank = await tester.startGesture(center);
    await tester.pump();
    await yank.moveBy(const Offset(50, 25)); // net ≈ 55.9 ≥ 48
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      _moodOpacity(tester),
      greaterThan(0.9),
      reason: '一步甩过 48px 的快速拖拽应即时进拖拽（即时 lane）',
    );
    expect(held.value, isTrue, reason: '即时 lane 拖拽应写 held=true');
    await yank.up();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_petTranslation(tester).dx.abs(), lessThan(0.5), reason: '应回锚');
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

  testWidgets('douzi pet 140r6: interactions grow affection (capped 100)', (
    tester,
  ) async {
    // #140 r6：好感度系统接入——rive 侧 drag.luau 计数在 0.1.11 下失效
    // （drag:905 contained error），fr 侧互动加分是好感度唯一增长入口：
    // 单击 +1、真实拖拽 +2，封顶 100；增长写进 VM `affection` 并随
    // pause/dispose 落盘（虚节点收尾即触发 dispose → 落盘）。
    final vm = await _pumpLoadedPage(tester);
    final affection = vm.number('affection');
    expect(affection, isNotNull, reason: '12-25 riv 应带 affection 属性');
    final center = tester.getCenter(find.byKey(kDouziPetPanelKey));

    final base = affection!.value.round();
    expect(base, 0, reason: '空存储加载后好感应为 0');

    // --- 单击 +1 ---
    await tester.tap(find.byKey(kDouziPetPanelKey), warnIfMissed: false);
    await tester.pump();
    expect(affection.value.round(), base + 1, reason: '单击应好感 +1');

    // --- 真实拖拽 +2 ---
    final drag = await tester.startGesture(center);
    await tester.pump();
    await drag.moveBy(const Offset(50, 25)); // 一步过即时线
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(affection.value.round(), base + 3, reason: '拖拽应好感 +2（累计 +3）');

    // --- 封顶 100：直接打满再互动 ---
    affection.value = 100;
    await tester.tap(find.byKey(kDouziPetPanelKey), warnIfMissed: false);
    await tester.pump();
    expect(affection.value.round(), 100, reason: '好感封顶 100 不再增长');
  }, skip: !_hasRiveNative());
}

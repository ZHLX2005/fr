// 小豆子桌宠行为验证：拖动跟手（含 PageView 横滑竞技场竞争）、
// 松手欠阻尼弹簧回锚（过冲后收敛回零）、抓起表情气泡亮起/放下淡出、
// 原地点按不产生位移。
//
// 需要 rive_native.dll 才能解码 douzi.riv：
//   复制 <pub cache>/rive_native-*/windows/bin/lib/release/rive_native.dll
//   到 仓库根/windows/bin/lib/debug/rive_native.dll 并带 FLUTTER_TEST=true 运行。
// 缺 dll 时自动跳过（避免无原生库的机器上整棵页面构建失败）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rive/rive.dart' as rive;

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

void main() {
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
    // profile JSON 加载 + RiveWidgetBuilder 异步建 controller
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
    expect(midDrag.dx, isNot(equals(0)), reason: '横向拖动不该被 PageView 吃掉');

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
}

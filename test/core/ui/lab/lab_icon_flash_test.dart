// 守卫：Lab 图标进入页面时不得出现空白帧。
//
// 根因（实测）：
//   1. LabDemoIcon 原先用 FutureBuilder 取 SVG 文本 —— 首帧
//      ConnectionState.none，渲染空 SizedBox（1 帧空白）。
//   2. 拿到文本后交给 SvgPicture.string —— vector_graphics 的
//      _loadAssetBytes 即使命中 _livePictureCache 也要 async + setState，
//      首帧渲染 placeholder（又 1 帧空白）。
//   合计至少 2 帧空白，48 个卡片同时发生 = 整屏图标闪一下。
//
// 修复后：SVG 文本 + PictureInfo 两级同步缓存命中时直接 CustomPaint 绘制。
//
// 预热色必须与 build 算出的色完全一致（colorize 文本是缓存 key），
// 所以走 [LabDemoIcon.prewarmForContext] —— 与 build 同一条口径。
//
// ⚠️ 刻意只用一个 testWidgets：多个用例连续跑时，本机 widget test 会在
// teardown 的 native 资源检查上 stall（实测 stall 在第 2 个用例）。
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/ui/lab/icons/main.dart';

void main() {
  testWidgets('预解析后首帧同步绘制，且色值/上限逻辑正确', (tester) async {
    debugResetLabDemoIconCache();

    // ── 1. 按 build 同口径预解析 ──
    final holder = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: SizedBox(key: holder))),
    );
    final ctx = holder.currentContext!;
    await tester.runAsync(() async {
      await LabDemoIcon.prewarmForContext(ctx, const ['01-clock']);
    });
    expect(debugReadySvgCount(), 1);
    expect(debugPictureCacheCount(), greaterThanOrEqualTo(1));

    // ── 2. 首帧必须同步绘制，不得走 SvgPicture 的异步路径 ──
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: LabDemoIcon(assetBaseName: '01-clock', size: 32)),
        ),
      ),
    );
    expect(
      find.byType(SvgPicture),
      findsNothing,
      reason: 'SVG 已预解析，不得再出现 SvgPicture 的异步 placeholder',
    );
    expect(
      find.byType(CustomPaint),
      findsWidgets,
      reason: '首帧即应有 CustomPaint 同步绘制 Picture',
    );
    expect(tester.takeException(), isNull);

    // ── 3. 主题切换按新色重新解析，不复用旧色 ──
    final before = debugPictureCacheCount();
    await tester.runAsync(() async {
      await LabDemoIcon.prewarmPictures(
        const ['01-clock'],
        ink: const Color(0xFF111111),
        accent: const Color(0xFF22AA55),
        brightness: Brightness.dark,
      );
    });
    expect(
      debugPictureCacheCount(),
      greaterThan(before),
      reason: '色值不同 → colorize 文本不同 → 必须新增缓存条目',
    );

    // ── 4. 缓存上限生效 ──
    await tester.runAsync(() async {
      for (var i = 0; i < 250; i++) {
        await LabDemoIcon.prewarmPictures(
          const ['01-clock'],
          ink: Color(0xFF000000 | ((i * 7919) & 0xFFFFFF)),
          accent: const Color(0xFF5B7CFA),
          brightness: Brightness.light,
        );
      }
    });
    expect(debugPictureCacheCount(), lessThanOrEqualTo(240));
  });
}

// lab demo 图标契约 — 端到端验证
//
// 强契约（任务 #41）：
//   DemoPage.iconAsset 是**必须实现**的抽象接口 —— 新增 demo 必须自带一张专属 SVG，
//   不再有「未登记 slug → 通用占位图标」的兜底通道（旧 labIconForDemoSlug 集中表已退役）。
//
// 防回归：
// 1. 所有已注册 demo 都声明合法 iconAsset（basename，不带 .svg），且互不重复
// 2. 每张资产真实可加载、可被矢量解析，且含主题色替换锚点（#2B3445 / #5B7CFA）
// 3. 双向一致：每个 demo 的 iconAsset 都有资产文件；每张资产都有 demo 引用（无孤儿）
//
// 与 demo_slug_test.dart 互相验证：这边是「demo → svg」，那边是「slug ↔ demo」。

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/lab/lab_bootstrap.dart';
import 'package:xiaodouzi_fr/lab/lab_container.dart';

const String _kIconDir = 'assets/lab-demo-icons/';

/// 已注册 demo（按实例去重——别名条目 value 指向同一实例）。
List<DemoPage> _uniqueDemos() {
  final seen = <DemoPage>{};
  return [
    for (final e in demoRegistry.getAll())
      if (seen.add(e.value)) e.value,
  ];
}

void main() {
  setUpAll(() {
    // rootBundle.loadString 需要 ServicesBinding（纯 test() 不会自动初始化）
    TestWidgetsFlutterBinding.ensureInitialized();
    bootstrapLab();
  });

  group('DemoPage.iconAsset 强契约', () {
    test('每个已注册 demo 都声明合法 iconAsset（小写 basename，不带 .svg）', () {
      final valid = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');
      final demos = _uniqueDemos();
      expect(demos.length, greaterThanOrEqualTo(58));
      for (final demo in demos) {
        expect(
          valid.hasMatch(demo.iconAsset),
          isTrue,
          reason: '${demo.runtimeType}（${demo.slug}）的 iconAsset="${demo.iconAsset}" '
              '不是合法 SVG basename（小写字母/数字/连字符，不带 .svg）',
        );
      }
    });

    test('iconAsset 与资产一一对应：每个 demo 都有专属图标，不重复', () {
      final byAsset = <String, String>{};
      for (final demo in _uniqueDemos()) {
        final prev = byAsset[demo.iconAsset];
        expect(
          prev,
          isNull,
          reason: '${demo.slug} 与 $prev 共用图标 ${demo.iconAsset}；'
              '每个 demo 必须有自己的专属 SVG',
        );
        byAsset[demo.iconAsset] = demo.slug;
      }
      // allDemoIconAssets 是「去重排序」视图：无重复时长度等于 demo 的图标数。
      expect(
        demoRegistry.allIconAssets.length,
        byAsset.length,
        reason: 'allDemoIconAssets 应与已注册 demo 的 iconAsset 集合一致（去重后）',
      );
    });

    test('全部 SVG 真实可加载、可矢量解析，主色锚点逐个齐全，强调色锚点覆盖集合', () async {
      var accentCount = 0;
      final bases = demoRegistry.allIconAssets;
      for (final base in bases) {
        final svg = await rootBundle.loadString('$_kIconDir$base.svg');
        expect(svg, contains('<svg'), reason: '$base.svg 不是合法 SVG');
        // 主题色化的 ink 替换依赖此锚点；丢失会导致图标不随主题明暗变色。
        final hasInk = svg.contains('#2B3445') || svg.contains('#2b3445');
        expect(hasInk, isTrue, reason: '$base.svg 缺少主色锚点 #2B3445，主题色化会失效');
        // 部分图标设计上就是纯单色（如 01-clock），accent 锚点不做逐个强求，
        // 只在集合级保证「绝大多数双色图标可随主题强调色切换」。
        if (svg.contains('#5B7CFA') || svg.contains('#5b7cfa')) {
          accentCount++;
        }
        // 真的喂给矢量管线解析一遍：坏路径 / 坏 transform 在这里就暴露，不等真机白图。
        final info = await vg.loadPicture(SvgStringLoader(svg), null);
        expect(
          info.size.width,
          greaterThan(0),
          reason: '$base.svg 解析后尺寸为空',
        );
        info.picture.dispose();
      }
      expect(
        bases.length,
        greaterThanOrEqualTo(58),
        reason: '当前表里有 ${bases.length} 个 SVG，少于预期；说明漏登记。',
      );
      expect(bases.toSet().length, bases.length, reason: '重复登记');
      expect(
        accentCount,
        greaterThan(bases.length * 2 ~/ 3),
        reason: '含强调色锚点 #5B7CFA 的 SVG 只有 $accentCount 个，'
            '远低于双色图标占比——可能色值被改动，强调色不再随主题切换',
      );
    });

    test('无孤儿资产：assets/lab-demo-icons 下每张 SVG 都有 demo 引用', () async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final files = manifest
          .listAssets()
          .where((k) => k.startsWith(_kIconDir) && k.endsWith('.svg'))
          .map((k) => k.substring(_kIconDir.length, k.length - 4))
          .toSet();
      final used = demoRegistry.allIconAssets.toSet();
      expect(files, isNotEmpty);
      expect(
        files.difference(used),
        isEmpty,
        reason: '这些 SVG 没有任何 demo 的 iconAsset 引用（孤儿资产）：'
            '${files.difference(used)}',
      );
      expect(
        used.difference(files),
        isEmpty,
        reason: '这些 iconAsset 找不到对应 SVG 文件：${used.difference(files)}',
      );
    });
  });
}
// IoC 容器 - 控制反转实现
// 用于管理和注册 Demo 页面

import 'package:flutter/material.dart';

/// Demo 页面基类
///
/// slug 设计原则：
/// - slug **必须**纯 ASCII（小写字母/数字/连字符），用于 `fr://lab/demo/{slug}`。
/// - slug 与 title 在子类文件内 **co-located**：新增 demo 时单文件声明，
///   无需跳到 lab_container 维护全局 map。
/// - 为什么必须 ASCII：`Uri.decodeComponent` 对原始中文字符串会抛
///   `Illegal percent encoding`，导致含中文的 fr:// URL 解析崩溃。
///   详见 reffenrece/Flutter-fr路由-注册规范与防腐蚀.md。
abstract class DemoPage {
  /// 人类可读的中文/英文标题（用于 UI 展示）
  String get title;

  /// 简短描述，用于卡片副标题
  String get description;

  /// fr:// 路由 slug，纯 ASCII，每个 demo **必须**显式声明。
  /// 命名约定：小写字母 + 数字 + 连字符。
  ///
  /// 示例：`'clock'`、`'rive-demo'`、`'notion-image-host'`。
  String get slug;

  /// 专属 SVG 图标资产 basename（对应 `assets/lab-demo-icons/{iconAsset}.svg`，
  /// 不含 `.svg` 后缀；小写字母/数字/连字符）。
  ///
  /// **必须实现**（abstract，无默认值）：新增 demo 必须自带一张专属 SVG ——
  /// 和 [slug]/[title] 一样 co-located 在本 demo 文件里声明，不再有
  /// 「未登记 → 通用占位图标」的兜底通道（旧 `labIconForDemoSlug(slug)` 集中表已退役）。
  ///
  /// 图形沿用设计稿的双色锚点：主轮廓 `#2B3445` + 强调点 `#5B7CFA`，
  /// viewBox 32×32（由 [LabDemoIcon] 按当前主题色替换，见 core/ui/lab/icons）。
  String get iconAsset;

  Widget buildPage(BuildContext context);

  /// 为 true 时，_DemoDetailPage 不显示 AppBar，demo 自行管理全屏布局
  bool get preferFullScreen => false;

  /// Demo 分类；默认 util（通用/工具）。
  /// 游戏类 demo 需 override 为 [DemoType.game] 以接入游戏中心。
  DemoType get type => DemoType.util;

  /// 快捷导航 / 底栏的 Material 图标（兜底位）。
  ///
  /// 导航优先渲染 [iconAsset] 的专属 SVG；仅在 SVG 加载失败时回退到这里
  /// （null → 游戏取 `GameMeta.icon`，其它按 [type] 给默认 icon）。
  /// 正常新 demo 只需实现 [iconAsset]，不必 override 本项。
  IconData? get navIcon => null;

  /// 运行时归属（默认 page）。决定核心运行态（连接 / 房间 / 长计时）随谁生灭：
  ///
  /// - `page`（默认）：随页面 State 生灭——pop 即终止。单机 demo 无需 override。
  /// - `session`：由 [demoSessionHost] 托管，离开页面不销毁，重进 reattach，
  ///   切 APP 回前台由 host 转发钩子做自动恢复。
  /// - `global`：进程级常驻。逃生舱不是目标——想升 global 先问该不该毕业出 lab
  ///   （搬进 lib/services 或 core 模块），真正够格的早已住在那里。
  ///
  /// 判据是「用户离开页面那一刻的预期」：它应该还在 → session；我用完了 → page。
  /// 设计全文见 docs/superpowers/specs/2026-10-12-demo-scope-design.md。
  DemoScope get scope => DemoScope.page;
}

/// Demo 运行时归属分组。
///
/// 与 [DemoType]（展示分类：游戏中心过滤）正交：type 决定「显示在哪」，
/// scope 决定「状态活多久」。
enum DemoScope { page, session, global }

/// Demo 分类 - 用于按类型过滤（如游戏中心）
enum DemoType { util, tool, game }

extension DemoTypeFilter on Iterable<MapEntry<String, DemoPage>> {
  /// 按 demo.type 过滤注册表条目。
  ///
  /// 使用示例：
  /// ```dart
  /// final games = demoRegistry.getAll().filterByType(DemoType.game);
  /// ```
  List<MapEntry<String, DemoPage>> filterByType(DemoType t) =>
      where((e) => e.value.type == t).toList();
}

/// Demo 注册表
///
/// 双索引：slug 主索引（URL 路由查），title 副索引（autoLink / 兼容查询）。
/// [getAll] 返回 slug 作 key 的 entries（URL 生成用 slug）。
class DemoRegistry {
  static final DemoRegistry _instance = DemoRegistry._internal();
  factory DemoRegistry() => _instance;
  DemoRegistry._internal();

  final Map<String, DemoPage> _bySlug = {};
  final Map<String, DemoPage> _byTitle = {};

  /// [DemoPage.iconAsset] 合法形态：小写字母/数字/连字符（不带 `.svg` 后缀）。
  static final RegExp _kIconAssetPattern = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

  /// 注册 demo。
  ///
  /// [key] 不传则用 [DemoPage.slug]（ASCII，推荐）。
  /// 传入 [key] 可覆盖（如特殊别名 / 兼容历史 slug）。
  void register(DemoPage demo, {String? key}) {
    final slug = key ?? demo.slug;
    assert(
      _kIconAssetPattern.hasMatch(demo.iconAsset),
      '${demo.runtimeType}.iconAsset 必须是小写 SVG basename（如 "01-clock"，不带 .svg），'
      '实际为 "${demo.iconAsset}"',
    );
    _bySlug[slug] = demo;
    _byTitle[demo.title] = demo;
  }

  /// 全部 demo，key 是 slug（用于生成 fr://lab/demo/{slug}）。
  List<MapEntry<String, DemoPage>> getAll() {
    return _bySlug.entries.toList();
  }

  /// 已注册 demo 的全部专属 SVG 图标 basename（去重、排序）——启动预热用。
  List<String> get allIconAssets =>
      _bySlug.values.map((d) => d.iconAsset).toSet().toList()..sort();

  /// 按 slug 或 title 查（兼容老调用方）。
  ///
  /// 优先查 slug；miss 再查 title（向后兼容中文 key 调用）。
  DemoPage? get(String key) => _bySlug[key] ?? _byTitle[key];

  /// 仅按 slug 查。
  DemoPage? getBySlug(String slug) => _bySlug[slug];

  /// 仅按 title 查（autoLink 用：文本里匹配中文 title → 找 demo → 取 slug）。
  DemoPage? getByTitle(String title) => _byTitle[title];

  int get count => _bySlug.length;
}


/// 全局 Demo 注册表 - 在 main.dart 初始化时注册
final demoRegistry = DemoRegistry();

/// 已注册 demo 的专属 SVG 图标 basename 全集（去重排序）——启动预热用：
/// `LabDemoIcon.prewarm(allDemoIconAssets)`（须在 bootstrapLab 之后调用）。
List<String> get allDemoIconAssets => demoRegistry.allIconAssets;

/// 路由名称常量
class LabRoutes {
  static const String lab = '/lab';
  static const String demo = '/lab/demo';
}

// 游戏子分类（GameCategory）与每款游戏的展示元数据已迁至
// lib/core/game_center/game_meta.dart —
// 分类是游戏中心的 UI 概念，不应污染 demo 容器层。

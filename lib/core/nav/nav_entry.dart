import 'package:flutter/material.dart';

/// 快捷导航分组（设置 Tab / 搜索过滤用）。
enum NavGroup {
  core,
  lab,
  game,
}

/// 核心入口 id：实验室浏览壳（底栏隐匿请求按 id 记名用，见
/// bottomBarVisibilityProvider）。
const kLabNavId = 'core-lab';

/// 核心入口 id：AI 中心（AI 助手外壳）。外壳的离开路径（侧边栏回退）按 id 记名。
const kAiNavId = 'core-ai';

/// demo 的钉选 nav id。目录注册与页面内引用（如底栏隐匿请求）共用这份推导，
/// 两处各写字面量会出现「请求挂在 id A、目录注册 id B」的静默失联。
String demoNavId(String slug) => 'demo:$slug';

/// 可钉选单元：1 demo / 1 模块 = 1 [NavEntry]。
///
/// [id] 稳定键（持久化用），禁止用展示文案。
class NavEntry {
  const NavEntry({
    required this.id,
    required this.title,
    required this.icon,
    required this.group,
    required this.builder,
    this.subtitle,
    this.labIconAsset,
    this.hidesBottomBar = false,
  });

  final String id;
  final String title;
  final IconData icon;
  final NavGroup group;

  /// 打开该单元时的页面。
  final WidgetBuilder builder;

  final String? subtitle;

  /// demo 专属 SVG 图标（Lab 图标集 basename，不含 .svg）。
  /// 非 null 时渲染处（底栏 / 设置钉选 / ⋯ 面板）优先用它替代 [icon]；
  /// null（核心入口 / 未登记 demo）走 [icon]。
  final String? labIconAsset;

  /// 选中该单元时主壳**不画**浮层快捷底栏（页面自带宽屏布局 / 自带返回栈）。
  ///
  /// 与 [bottomBarVisibilityProvider] 的区别：那边是页面运行时按 nav id 动态
  /// 请求（Lab 面板铺开才隐）；这里是入口的**静态属性**，主壳只在选中它时生效，
  /// 不存在「两个常驻页互相覆盖请求」的竞争（AI 助手外壳即靠这条）。
  final bool hidesBottomBar;

  String get groupLabel => switch (group) {
        NavGroup.core => '核心',
        NavGroup.lab => '实验室',
        NavGroup.game => '游戏',
      };
}

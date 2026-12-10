// 原型注册表：新增一个 UI 原型 = 建一个页面 + 在这里加一行。
//
// 约定：
// - 原型页面放在 lib/dev/ui_lab/prototypes/<name>/，假数据与页面同目录。
// - 原型只消费 Flutter / 项目主题 / core/ui，不接真实业务与本地存储。
// - 需要沉淀为基础设施的交互，抽到 lib/core/ui/global/<类别>/ 后再让原型消费
//   （第一个例子：swipe_shell）。

import 'package:flutter/material.dart';

import 'prototypes/blank_canvas/blank_canvas_page.dart';
import 'prototypes/calendar/calendar_prototype_page.dart';
import 'prototypes/swipe_shell/swipe_shell_page.dart';

/// 一个可打开的 UI 原型。
class UiLabPrototype {
  const UiLabPrototype({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    required this.builder,
    this.tags = const [],
  });

  /// 稳定 id（原型台内部用，ASCII）。
  final String id;

  final String title;
  final String description;
  final IconData icon;

  /// 原型页面构造器。context 来自视口画布内部，已带调试视口的 MediaQuery。
  final WidgetBuilder builder;

  /// 卡片上的能力标签。
  final List<String> tags;
}

/// 当前可用的原型列表（顺序即展示顺序）。
final List<UiLabPrototype> kUiLabPrototypes = [
  UiLabPrototype(
    id: 'swipe-shell',
    title: '左右滑外壳',
    description: '侧栏 + 主卡堆叠，右滑展开 / 左滑收起；带调参面板与三种手势竞争样例。',
    icon: Icons.swipe_rounded,
    tags: const ['基础设施', '手势', '视觉'],
    builder: (_) => const SwipeShellPrototypePage(),
  ),
  UiLabPrototype(
    id: 'calendar',
    title: '茶禅日历',
    description: '正式 CalendarPage + 内存假数据：年 / 月 / 周 / 日 / 日程五页签，'
        '月历收展、翻周翻月、事件拖拽都能直接调。',
    icon: Icons.calendar_month_rounded,
    tags: const ['页面', '假数据'],
    builder: (_) => const CalendarPrototypePage(),
  ),
  UiLabPrototype(
    id: 'blank-canvas',
    title: '空白画布',
    description: '新原型的起点：复制这个目录，换成你的页面即可。',
    icon: Icons.crop_square_rounded,
    tags: const ['模板'],
    builder: (_) => const BlankCanvasPage(),
  ),
];
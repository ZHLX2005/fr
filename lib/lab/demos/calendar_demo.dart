import 'package:flutter/material.dart';

import '../../core/calendar/presentation/calendar_page.dart';
import '../../core/nav/nav_route.dart';
import '../../core/ui/global/nav/quick_nav_bottom_bar.dart';
import '../lab_container.dart';

/// 日历待办：仿滴答清单的月/周/日视图，任务存 SQLite。
///
/// slug 保持 'calendar' 以兼容 `fr://lab/demo/calendar` 路由。
class CalendarDemo extends DemoPage {
  @override
  String get title => '日历';

  @override
  String get slug => 'calendar';

  @override
  String get iconAsset => '02-calendar-todo';

  @override
  String get description => '月/周/日视图 · 拖拽折叠 · SQLite 任务';

  @override
  bool get preferFullScreen => true;

  @override
  Widget buildPage(BuildContext context) {
    // 钉在快捷底栏时是壳根页（canPop=false），底栏以浮层盖在页面上，
    // 页面内容要整体收在底栏之上，否则日面板底部的快速添加会藏在栏下；
    // 从 Lab push 进来时没有底栏，不预留。
    final reserve = context.navCanPop
        ? 0.0
        : QuickNavBottomBar.bodyBottomReserve(context);
    return CalendarPage(bottomBarReserve: reserve);
  }
}

void registerCalendarDemo() {
  demoRegistry.register(CalendarDemo());
}

// 日历调试台根 App：URL 参数解析 + 主题 + 假数据注入。
//
// 页面本体是正式 `CalendarPage`（见 main.dart 说明），这里只负责三件事：
// 1. 从 URL 读初始状态（tab / collapsed / dark），方便自动化截图；
// 2. 把内存仓储注入 Riverpod，绕开 SQLite / Hive；
// 3. 顶栏之外不加任何调试 UI——日历页本身占满窗口，与真机观感一致。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/calendar/presentation/calendar_page.dart';
import '../../core/storage/sqlite/sqlite_providers.dart';
import '../../core/theme/app_theme.dart';
import 'calendar_lab_repository.dart';

class CalendarLabApp extends StatefulWidget {
  const CalendarLabApp({super.key});

  /// URL 页签名 → 页签索引（0 年 / 1 月 / 2 周 / 3 日 / 4 日程）。
  static int tabFromKey(String? key) {
    return switch (key) {
      'year' => 0,
      'week' => 2,
      'day' => 3,
      'agenda' => 4,
      _ => 1,
    };
  }

  @override
  State<CalendarLabApp> createState() => _CalendarLabAppState();
}

class _CalendarLabAppState extends State<CalendarLabApp> {
  // 仓储实例必须只建一次：放在 build 里每次重建都会重置种子数据，
  // 调试中拖拽 / 勾选的结果会凭空消失。
  final CalendarLabRepository _repository = CalendarLabRepository();
  final CalendarLabSettings _settings = CalendarLabSettings();

  @override
  Widget build(BuildContext context) {
    final query = Uri.base.queryParameters;
    // `#dark` 这种手敲 hash 也认，与 lib/lab/demos/calendar/main.dart 一致。
    final fragment = Uri.base.fragment;
    final dark = query.containsKey('dark') || fragment.contains('dark');
    final collapsed = query.containsKey('collapsed');
    final tab = CalendarLabApp.tabFromKey(query['tab'] ?? fragment);
    final mode = dark ? AppThemeMode.dark : AppThemeMode.zen;

    return ProviderScope(
      overrides: [
        // CalendarPage 读到非 null 的 override 后直接使用，不再打开
        // SQLite / Hive——浏览器里没有平台实现，不覆盖会落到 Hive 兜底
        // 并在 web 上失败。
        sqliteCalendarRepositoryProvider.overrideWithValue(_repository),
        sqliteSettingsRepositoryProvider.overrideWithValue(_settings),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: '茶禅日历 · 调试台',
        theme: AppTheme.getThemeData(mode),
        home: Scaffold(
          body: CalendarPage(
            initialTab: tab,
            initialCollapsed: collapsed,
          ),
        ),
      ),
    );
  }
}

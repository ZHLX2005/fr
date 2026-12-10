// 日历页原型：把正式 CalendarPage 接进 UI 原型台。
//
// 与 lib/dev/calendar_lab/main.dart 同源——同一个页面、同一套内存假数据，
// 区别只在入口：
// - calendar_lab：独立 Web 入口，占满整个窗口，适合专心调日历；
// - 这里：原型台里的一个卡片，能借用原型台的比例 / 缩放工具栏。
//
// 不复制 UI：复制一份日历到 lib/dev 会让后续每次修改都要改两处，
// 原型和实际页面立刻分叉。假数据仓储见 calendar_lab_repository.dart。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/calendar/presentation/calendar_page.dart';
import '../../../../core/storage/sqlite/sqlite_providers.dart';
import '../../../calendar_lab/calendar_lab_repository.dart';

class CalendarPrototypePage extends StatefulWidget {
  const CalendarPrototypePage({super.key});

  @override
  State<CalendarPrototypePage> createState() => _CalendarPrototypePageState();
}

class _CalendarPrototypePageState extends State<CalendarPrototypePage> {
  // 仓储只建一次：原型台里切比例 / 缩放都会重建页面子树，实例放在
  // build 里会让种子数据反复重置。
  final CalendarLabRepository _repository = CalendarLabRepository();
  final CalendarLabSettings _settings = CalendarLabSettings();

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        sqliteCalendarRepositoryProvider.overrideWithValue(_repository),
        sqliteSettingsRepositoryProvider.overrideWithValue(_settings),
      ],
      child: const CalendarPage(),
    );
  }
}

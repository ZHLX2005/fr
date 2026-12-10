// 日历 UI 调试台 —— 浏览器里的日历页快速调试环境。
//
// 启动：
//   flutter run -d chrome -t lib/dev/calendar_lab/main.dart
//
// 只构建：
//   flutter build web --release --pwa-strategy=none -t lib/dev/calendar_lab/main.dart
//
// 调试直达（URL query，优先）：
//   ?tab=year|month|week|day|agenda   指定首个页签（默认 month）
//   ?collapsed=1                      月页初始收成单周
//   ?dark=1                           暗色主题
//
// 设计要点：
// - **页面本体就是正式 `CalendarPage`**，不复制一份 UI：复制会让修改变成
//   两处维护，原型与实际页面立刻分叉。这里只把存储换成内存假数据。
// - `ProviderScope` 覆盖 `sqliteCalendarRepositoryProvider` /
//   `sqliteSettingsRepositoryProvider` 后，`CalendarPage._bindStorage`
//   走 override 分支，不会去打开 SQLite / Hive——浏览器里可以直接跑。
// - 假数据是**可写的内存仓储**（增删改勾选都会生效），不是只读桩，
//   调试交互时不用每次都改种子数据。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'calendar_lab_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 构建期异常打到 console：release web 默认静默，无头浏览器排查「白屏」
  // 时至少能看到是哪一层炸了。
  FlutterError.onError = (details) {
    // ignore: avoid_print
    print('FLUTTER_ERROR ${details.exceptionAsString()}');
    FlutterError.presentError(details);
  };
  runApp(const ProviderScope(child: CalendarLabApp()));
}

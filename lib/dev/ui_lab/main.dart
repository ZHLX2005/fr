// UI 原型台 — 独立浏览器入口。
//
// 启动（推荐）：
//   flutter run -d chrome -t lib/dev/ui_lab/main.dart
//
// 也可以只构建：
//   flutter build web --release -t lib/dev/ui_lab/main.dart
//
// 刻意不引入 main.dart 的启动链（Hive / SQLite / MethodChannel / Rive），
// 保证 web 上任何一台机器都能直接起。

import 'package:flutter/material.dart';

import 'ui_lab_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const UiLabApp());
}
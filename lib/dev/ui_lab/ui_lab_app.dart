// UI 原型台（开发入口）——浏览器里的快速 UI 调试环境。
//
// 启动：
//   flutter run -d chrome -t lib/dev/ui_lab/main.dart
//
// 设计约束：
// - 只依赖 Flutter / 项目主题 / core/ui，不碰 Hive、SQLite、MethodChannel、
//   Rive、网络 —— 保证任何机器上 `-t` 都能直接起来。
// - 原型一律用假数据；真业务接入是原型定稿之后的事。
// - 主题在 [UiLabScope] 里切换，原型页面无需逐层传参。

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'ui_lab_home.dart';

/// 原型台根 App：主题状态 + MaterialApp。
class UiLabApp extends StatefulWidget {
  const UiLabApp({super.key});

  @override
  State<UiLabApp> createState() => _UiLabAppState();
}

class _UiLabAppState extends State<UiLabApp> {
  AppThemeMode _mode = AppThemeMode.zen;

  @override
  Widget build(BuildContext context) {
    return UiLabScope(
      themeMode: _mode,
      onThemeModeChanged: (mode) => setState(() => _mode = mode),
      child: MaterialApp(
        title: 'UI Lab',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.getThemeData(_mode),
        home: const UiLabHomePage(),
      ),
    );
  }
}

/// 把当前主题与切换入口暴露给原型页 / 调参弹层。
///
/// 放在 MaterialApp 外层：push 出来的原型路由仍是它的后代，
/// `UiLabScope.maybeOf(context)` 在弹层里也能拿到。
class UiLabScope extends InheritedWidget {
  const UiLabScope({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    required super.child,
  });

  final AppThemeMode themeMode;
  final ValueChanged<AppThemeMode> onThemeModeChanged;

  static UiLabScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UiLabScope>();

  @override
  bool updateShouldNotify(UiLabScope oldWidget) =>
      themeMode != oldWidget.themeMode;
}
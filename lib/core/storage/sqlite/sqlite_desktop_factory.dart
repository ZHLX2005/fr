/// 平台数据库工厂初始化（条件导出门面）。
///
/// 桌面端（Windows/Linux）用 `sqflite_common_ffi` 的 FFI 工厂替代默认
/// 平台工厂——sqflite 插件没有 Windows/Linux 实现。移动端 / 其它平台
/// 保持默认工厂不变。
///
/// 条件导入的原因：`sqflite_common_ffi` 依赖 `dart:ffi`，直接 import
/// 会把 web 构建编译路径炸掉；web 走 [initDesktopFactoryNone] 空实现。
library;

export 'sqlite_desktop_factory_none.dart'
    if (dart.library.io) 'sqlite_desktop_factory_io.dart';

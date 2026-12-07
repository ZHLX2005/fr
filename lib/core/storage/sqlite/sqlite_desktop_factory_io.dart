/// IO 平台的 FFI 数据库工厂初始化。
///
/// 仅 Windows / Linux 需要切换到 FFI 工厂（sqflite 插件没有这两端的
/// 平台实现）；Android/iOS/macOS 沿用默认平台工厂，不能覆盖。
///
/// `sqfliteFfiInit` + `databaseFactory = databaseFactoryFfi` 必须发生在
/// 任何 `openDatabase` 之前（见 SqliteStore.open）。
library;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

bool _initialized = false;

/// 幂等初始化平台数据库工厂；桌面端切换到 FFI 工厂，其余平台 no-op。
void initSqliteDesktopFactory() {
  if (_initialized) return;
  if (defaultTargetPlatform != TargetPlatform.windows &&
      defaultTargetPlatform != TargetPlatform.linux) {
    return;
  }
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  _initialized = true;
}

import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kIsWeb, TargetPlatform;

import 'sqlite.dart';

/// 一次 SQLite 打开尝试的结果。
///
/// 失败不再是「吞掉只打 debugPrint」：原因随 [error] 带回组合根，
/// 由组合根注入 `sqliteInitErrorProvider`，UI（存储分析「数据库」页签）
/// 才能把真根因显示给用户，而不是一律显示「平台未启用」。
class SqliteOpenOutcome {
  const SqliteOpenOutcome({this.storage, this.error});

  final SqliteStorage? storage;

  /// 打开失败的原因（平台支持但 openDatabase 抛错时非 null）。
  final String? error;

  bool get platformUnsupported => storage == null && error == null;
}

/// 打开 SQLite。Web / 不支持平台返回 unsupported；失败也不抛出启动异常。
///
/// 桌面端（Windows/Linux）经 `sqflite_common_ffi` 走 FFI 实现（由
/// [initSqliteDesktopFactory] 幂等初始化），原生 sqlite3 库由
/// `sqlite3_flutter_libs` 打进构建产物；移动端沿用平台自带 SQLite。
///
/// 数据库生命周期由组合根持有，再把 `SqliteStorage` 注入 Provider；
/// feature 代码不允许自己打开数据库，只允许读 `sqliteStorageProvider`。
Future<SqliteOpenOutcome> openSqliteStorageIfSupported() async {
  if (kIsWeb) return const SqliteOpenOutcome();

  initSqliteDesktopFactory();

  final supported = defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux;
  if (!supported) {
    debugPrint('[sqlite] 当前平台未启用 SQLite');
    return const SqliteOpenOutcome();
  }

  try {
    final storage = await SqliteStorage.open();
    debugPrint('[sqlite] 已初始化: ${storage.databasePath}');
    return SqliteOpenOutcome(storage: storage);
  } catch (e, st) {
    debugPrint('[sqlite] 初始化失败（不影响启动）: $e');
    debugPrint('$st');
    return SqliteOpenOutcome(error: '$e');
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../calendar_store.dart';
import 'sqlite_bootstrap.dart';
import 'sqlite_browser.dart';
import 'sqlite_storage.dart';

/// SQLite 存储实例。
///
/// 默认 `null`（Web / 未启用平台 / 打开失败）。组合根（main.dart）在启动期
/// 打开成功后用 `overrideWith` 预置实例；打开失败时保持 null 并把原因写入
/// [sqliteInitErrorProvider]，UI 可通过 `notifier.retry()` 惰性重试。
/// feature 代码只允许读这个 provider，不允许自己 `openDatabase`。
final sqliteStorageProvider = NotifierProvider<SqliteStorageNotifier,
    SqliteStorage?>(SqliteStorageNotifier.new);

/// 组合根记录的启动期打开失败原因（打开成功 / 平台不支持时为 null）。
///
/// UI 用它区分「平台没启用」和「打开失败（原因如下）」——旧版把两者都
/// 显示成「未启用」，Android 上 openDatabase 抛错时根因就被吞掉了。
final sqliteInitErrorProvider = Provider<String?>((ref) => null);

/// [sqliteStorageProvider] 的状态持有者。
///
/// 组合根用 `overrideWith(() => _PreloadedSqliteStorage(storage))` 预置
/// 启动期打开的实例；未覆盖时 build 返回 null（惰性打开由 retry 承担）。
class SqliteStorageNotifier extends Notifier<SqliteStorage?> {
  @override
  SqliteStorage? build() => null;

  /// 重新尝试打开数据库。成功则更新状态并返回 null；失败返回原因
  /// （状态保持 null，不影响现有 Hive 兜底）。
  Future<String?> retry() async {
    final outcome = await openSqliteStorageIfSupported();
    final storage = outcome.storage;
    if (storage != null) {
      state = storage;
      return null;
    }
    return outcome.error ?? '当前平台未启用 SQLite';
  }
}

/// 设置访问层。数据库不可用时为 `null`，调用方必须显式处理。
///
/// 对外暴露领域契约而不是 [SqliteSettingsRepository]，这样页面和测试都
/// 不需要认识 SQLite 类型，也不会绕开仓储直接碰数据库。
final sqliteSettingsRepositoryProvider = Provider<KeyValueRepository?>((ref) {
  return ref.watch(sqliteStorageProvider)?.settings;
});

/// 日历任务访问层。数据库不可用时为 `null`，页面须显式处理空状态。
final sqliteCalendarRepositoryProvider = Provider<CalendarTaskRepository?>((
  ref,
) {
  return ref.watch(sqliteStorageProvider)?.calendar;
});

/// 只读数据库浏览器。存储分析「数据库」页签读它；数据库不可用时为 null。
final sqliteBrowserProvider = Provider<SqliteDatabaseBrowser?>((ref) {
  return ref.watch(sqliteStorageProvider)?.browser;
});

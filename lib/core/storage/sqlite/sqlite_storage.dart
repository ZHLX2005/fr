import 'sqlite_browser.dart';
import 'sqlite_calendar_repository.dart';
import 'sqlite_migrations.dart';
import 'sqlite_settings_repository.dart';
import 'sqlite_store.dart';

/// 应用 SQLite 存储的**唯一对外入口**。
///
/// 生命周期由组合根（`main.dart`）持有，并通过 Riverpod provider 注入；
/// 本类不提供全局单例，也不向外暴露低层 [SqliteStore]。
class SqliteStorage {
  SqliteStorage._(this._store)
    : settings = SqliteSettingsRepository(_store),
      calendar = SqliteCalendarRepository(_store),
      browser = SqliteDatabaseBrowserImpl(_store);

  final SqliteStore _store;

  /// 设置类数据访问层。
  final SqliteSettingsRepository settings;

  /// 日历任务数据访问层。
  final SqliteCalendarRepository calendar;

  /// 只读数据库浏览器（存储分析「数据库」页签用）。
  final SqliteDatabaseBrowser browser;

  String get databasePath => _store.databasePath;

  /// 打开数据库并跑完迁移。
  ///
  /// [path] 仅供测试或特殊环境指定；正常运行时走平台默认 databases 目录。
  static Future<SqliteStorage> open({String? path}) async {
    final store = await SqliteStore.open(path: path);
    return SqliteStorage._(store);
  }

  Future<void> close() => _store.close();

  /// 全库概览统计（存储分析面板用）：各表行数与任务完成数。
  Future<SqliteStorageStats> stats() async {
    final taskRows = await _store.query(
      SqliteMigrations.calendarTasksTable,
      columns: const ['id', 'completed_at'],
    );
    final settingsRows = await _store.query(
      SqliteMigrations.appSettingsTable,
      columns: const ['key'],
    );
    return SqliteStorageStats(
      databasePath: _store.databasePath,
      calendarTaskCount: taskRows.length,
      completedTaskCount: taskRows
          .where((row) => row['completed_at'] != null)
          .length,
      settingsCount: settingsRows.length,
    );
  }
}

/// SQLite 概览统计（只读快照）。
class SqliteStorageStats {
  const SqliteStorageStats({
    required this.databasePath,
    required this.calendarTaskCount,
    required this.completedTaskCount,
    required this.settingsCount,
  });

  final String databasePath;
  final int calendarTaskCount;
  final int completedTaskCount;
  final int settingsCount;

  int get totalRows => calendarTaskCount + settingsCount;
}

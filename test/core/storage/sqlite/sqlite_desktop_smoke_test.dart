import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/calendar/domain/calendar_task.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite.dart';

/// 桌面端 SQLite 真实落库冒烟（#51「数据库未启用 / demo 数据没进 sqlite」）：
///
///   · Windows/Linux 经 FFI 工厂真实打开数据库文件；
///   · create → 关闭 → 重新打开 → 数据仍在（证明不是内存态）；
///   · 完成态切换与 stats() 概览可用（存储分析页的「数据库」页签数据源）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SQLite 桌面 FFI：任务真实落库并在重开后保留', () async {
    // flutter test 默认 targetPlatform=android，这里强制成 windows 以走
    // 真实桌面分支（sqflite_common_ffi），否则工厂初始化会被平台判断跳过。
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    initSqliteDesktopFactory();

    final dir = await Directory.systemTemp.createTemp('fr_sqlite_smoke');
    final dbPath = '${dir.path}${Platform.pathSeparator}smoke.db';
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final day = DateTime(2026, 12, 7);
    late int taskId;

    final storage = await SqliteStorage.open(path: dbPath);
    expect(File(dbPath).existsSync(), isTrue, reason: '数据库文件应真实存在');

    final created = await storage.calendar.create(
      CalendarTaskDraft(
        title: '冒烟任务',
        notes: '落库校验',
        start: DateTime(2026, 12, 7, 9),
        end: DateTime(2026, 12, 7, 10),
        allDay: false,
      ),
    );
    taskId = created.id;

    await storage.settings.write('smoke_key', 'smoke_value');
    await storage.close();

    // 重开：数据必须来自磁盘而不是内存。
    final reopened = await SqliteStorage.open(path: dbPath);
    addTearDown(reopened.close);

    final tasks = await reopened.calendar.tasksOnDay(day);
    expect(tasks.length, 1);
    expect(tasks.single.title, '冒烟任务');
    expect(tasks.single.id, taskId);

    // 完成态切换回写。
    await reopened.calendar.toggleCompleted(tasks.single);
    final afterToggle = await reopened.calendar.tasksOnDay(day);
    expect(afterToggle.single.completed, isTrue);

    // 设置项同样落库。
    expect(await reopened.settings.read('smoke_key'), 'smoke_value');

    // 概览统计（存储分析页使用）。
    final stats = await reopened.stats();
    expect(stats.calendarTaskCount, 1);
    expect(stats.completedTaskCount, 1);
    expect(stats.settingsCount, greaterThanOrEqualTo(1));
    expect(stats.databasePath, dbPath);
  });
}

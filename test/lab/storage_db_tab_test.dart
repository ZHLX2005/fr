// 存储分析「数据库」页签：表切换 / 分页 / 字段明细的 UI 守卫。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/storage/sqlite/sqlite.dart';
import 'package:xiaodouzi_fr/lab/demos/storage_db_tab.dart';

const _longNotes = '这是一段很长很长的备注，用于验证行内截断与明细页完整显示。';

class _FakeBrowser implements SqliteDatabaseBrowser {
  final List<Map<String, Object?>> _rows = List.generate(
    45,
    (i) => <String, Object?>{
      'id': i + 1,
      'title': '任务 ${i + 1}',
      'notes': i == 0 ? _longNotes : null,
    },
  );

  @override
  String get databasePath => r'C:\data\xiaodouzi_fr.sqlite';

  @override
  Future<List<SqliteTableInfo>> listTables() async => const [
    SqliteTableInfo(name: 'app_settings', rowCount: 1),
    SqliteTableInfo(name: 'calendar_tasks', rowCount: 45),
  ];

  @override
  Future<SqliteRowPage> readTable(
    String table, {
    required int limit,
    required int offset,
  }) async {
    if (table == 'app_settings') {
      return SqliteRowPage(
        table: table,
        columns: const [
          SqliteColumnInfo(
            name: 'key',
            type: 'TEXT',
            notNull: true,
            primaryKey: true,
          ),
          SqliteColumnInfo(
            name: 'value',
            type: 'TEXT',
            notNull: true,
            primaryKey: false,
          ),
        ],
        rows: const [
          {'key': 'calendar.showCompleted', 'value': 'true'},
        ],
        totalRows: 1,
        offset: offset,
        limit: limit,
      );
    }
    return SqliteRowPage(
      table: table,
      columns: const [
        SqliteColumnInfo(
          name: 'id',
          type: 'INTEGER',
          notNull: true,
          primaryKey: true,
        ),
        SqliteColumnInfo(
          name: 'title',
          type: 'TEXT',
          notNull: true,
          primaryKey: false,
        ),
        SqliteColumnInfo(
          name: 'notes',
          type: 'TEXT',
          notNull: false,
          primaryKey: false,
        ),
      ],
      rows: _rows.skip(offset).take(limit).toList(),
      totalRows: _rows.length,
      offset: offset,
      limit: limit,
    );
  }
}

Future<void> _pump(
  WidgetTester tester, {
  SqliteDatabaseBrowser? browser,
}) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (browser != null) sqliteBrowserProvider.overrideWithValue(browser),
      ],
      child: const MaterialApp(home: Scaffold(body: StorageDbTab())),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('无 SQLite 时展示平台说明', (tester) async {
    await _pump(tester);
    expect(find.text('当前平台未启用 SQLite'), findsOneWidget);
    expect(find.text('重新检测'), findsOneWidget);
  });

  testWidgets('表切换 + 分页 + 每页行数 + 字段明细', (tester) async {
    await _pump(tester, browser: _FakeBrowser());

    // 默认选中第一张表 app_settings（表 chips + 数据卡标题各出现一次）
    expect(find.text('app_settings'), findsWidgets);
    expect(find.text('calendar.showCompleted'), findsOneWidget);

    // 切到 calendar_tasks
    await tester.tap(find.text('calendar_tasks'));
    await tester.pumpAndSettle();
    expect(find.text('任务 1'), findsOneWidget);
    expect(find.text('1-20 / 45'), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);

    // 下一页
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('任务 21'), findsOneWidget);
    expect(find.text('21-40 / 45'), findsOneWidget);
    expect(find.text('2/3'), findsOneWidget);

    // 每页 10 行
    await tester.tap(find.byTooltip('每页行数'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10 行/页'));
    await tester.pumpAndSettle();
    expect(find.text('1-10 / 45'), findsOneWidget);
    expect(find.text('1/5'), findsOneWidget);

    // 点行 → 字段明细展示完整值（行内是截断的）
    await tester.tap(find.text('任务 1'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 行 · 3 个字段'), findsOneWidget);
    expect(
      find.widgetWithText(SelectableText, _longNotes),
      findsOneWidget,
      reason: '明细页应展示完整字段值',
    );
  });
}
